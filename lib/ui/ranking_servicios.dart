/// Ranking de compradores de Servicios (post-1.8.0, ítem 9).
///
/// Quién compra más dosis y agua, por monto neto. Visible para el
/// dueño y para entrenadores con el permiso `can_ver_ranking_servicios`
/// (apagado por defecto; lo gestiona el dueño en Control de Acceso).
library;

import 'package:flutter/material.dart';

import '../auth.dart';
import '../cliente_protegido.dart';
import '../localdb.dart';
import '../negocio.dart' show fmtMonto;
import '../permisos_entrenador.dart';
import '../servicios.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'widgets.dart';
import '../app_log.dart';

class RankingServiciosScreen extends StatefulWidget {
  const RankingServiciosScreen({super.key});

  @override
  State<RankingServiciosScreen> createState() =>
      _RankingServiciosScreenState();
}

class _RankingServiciosScreenState extends State<RankingServiciosScreen> {
  bool _cargando = true;
  // SL-7 (G06-1): el fallo de carga se VE (EstadoError con
  // Reintentar, el patrón de la pantalla principal); antes el
  // ranking caía en «Sin compras» en silencio.
  bool _errorCarga = false;
  bool _esteMes = false;
  List<Map<String, dynamic>> _todas = [];
  List<Map<String, dynamic>> _filas = [];
  // 1.14 (D13): padrón local para el fallback de nombres.
  Map<int, String> _nombresPorId = {};
  // 1.39 G-A-36: protegidos a EXCLUIR del ranking cuando
  // quien mira NO es el dueño (el dueño no lo puebla: ve
  // todo, como en el historial X4-04).
  Set<int> _protegidosIds = const {};
  // 1.39 (Argón M3B-08): ventas con reverso aún en cola
  // (reversosPendientesVentaIds): salen del cálculo vía
  // ventasServicioSinReversos, como en Estadísticas e
  // Historial.
  Set<int> _reversosPendientes = const {};
  // 1.49 (A8e-26): la puerta de permiso se evalúa ANTES de
  // cargar — antes initState leía ventas y clientes enteros
  // aunque el build fuera a denegar la pantalla.
  bool _sinPermiso = false;
  // A8e-27: token de generación de carga.
  int _genCarga = 0;
  // A8e-11: memo del último cálculo del ranking.
  Object? _memoRankingClave;

  @override
  void initState() {
    super.initState();
    _sinPermiso = !AuthService().isOwner &&
        !PermisosEntrenador().canVerRankingServicios;
    if (!_sinPermiso) _cargar();
  }

  Future<void> _cargar() async {
    // 1.36 H-C2 (136-733): el refresco manual marca la
    // carga y limpia el error al empezar, igual que la
    // pantalla hermana de estadísticas.
    if (mounted) {
      setState(() {
        _cargando = true;
        _errorCarga = false;
      });
    }
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarDatos();
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted) setState(() => _errorCarga = true);
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos() async {
    final gen = ++_genCarga;
    final ventas =
        await LocalDb.instance.allMirror('servicio_ventas');
    // 1.39 (Argón M3B-08): las ventas con reverso aún en
    // cola (sin espejar) también salen del ranking — era
    // la única superficie de Servicios que alimentaba su
    // cálculo con las ventas en crudo.
    final reversosPend = await reversosPendientesVentaIds();
    final clientes = await LocalDb.instance.allMirror('clientes');
    final nombres = <int, String>{};
    for (final c in clientes) {
      final id = (c['id'] as num?)?.toInt();
      final nombre = '${c['nombre'] ?? ''}'.trim();
      if (id != null && nombre.isNotEmpty) nombres[id] = nombre;
    }
    // 1.39 G-A-36: blindaje de protegidos — para el
    // no-dueño, los protegidos se excluyen del ranking
    // entero (X4-04 cerró Historial y Detalle; esta era la
    // tercera puerta). El conjunto nace del mismo espejo
    // de clientes y con el mismo predicado que el
    // historial. El dueño no lo puebla: ve todo.
    var protegidosIds = const <int>{};
    if (!AuthService().isOwner) {
      protegidosIds = <int>{
        for (final c in clientes)
          if (clienteEstaProtegido(c) &&
              (c['id'] as num?)?.toInt() != null)
            (c['id'] as num).toInt(),
      };
    }
    if (mounted && gen == _genCarga) {
      setState(() {
        _todas = ventas;
        _nombresPorId = nombres;
        _protegidosIds = protegidosIds;
        _reversosPendientes = reversosPend;
        _cargando = false;
        _errorCarga = false;
        _recalcular();
      });
    }
  }

  void _recalcular() {
    // A8e-11: mismo insumo + mismo período ⇒ mismo ranking;
    // no se recalcula en cada build/toque redundante.
    final clave = (
      identityHashCode(_todas),
      _esteMes,
      identityHashCode(_reversosPendientes),
      identityHashCode(_nombresPorId),
      identityHashCode(_protegidosIds),
    );
    if (_memoRankingClave == clave) return;
    _memoRankingClave = clave;
    String? desde;
    if (_esteMes) {
      final n = ahoraHabana();
      desde = '${n.year.toString().padLeft(4, '0')}-'
          '${n.month.toString().padLeft(2, '0')}-01';
    }
    // 1.39 (Argón M3B-08): sin reversos (espejados y en
    // cola), como las demás superficies de Servicios.
    _filas = rankingServicios(
        ventasServicioSinReversos(_todas,
            reversadasExtra: _reversosPendientes),
        desde: desde,
        nombresPorId: _nombresPorId,
        clientesProtegidosIds: _protegidosIds);
  }

  @override
  Widget build(BuildContext context) {
    // Argón stats MEDIO: el docstring promete dueño + permiso
    // can_ver_ranking_servicios, pero el build no lo comprobaba y
    // dependía de que el menú ocultara el botón.
    // A8e-26: la decisión se tomó en initState (antes de
    // cargar dato alguno); el build solo la pinta.
    if (_sinPermiso) {
      return Scaffold(
          appBar: appBarIron(context, 'Ranking de Servicios'),
          body: const Center(
              child: Text('No tienes permiso para ver el ranking.')));
    }
    return Scaffold(
      appBar: appBarIron(
        context,
        'Ranking de Servicios',
        acciones: [
          // 1.36 H-C2 (136-733): actualizar manual con
          // estado de carga (antes solo el error recargaba).
          IconButton(
            tooltip: 'Actualizar',
            icon: _cargando
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
            onPressed: _cargando ? null : _cargar,
          ),
        ],
      ),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando ranking…')
          : _errorCarga
              ? EstadoError(
                  titulo: 'No se pudo cargar el ranking',
                  detalle:
                      // F2B-23: la carga es de espejos LOCALES — su causa
                      // real no es la conexión.
                      'No se pudo leer la copia local de este teléfono: vuelve a intentarlo.',
                  onReintentar: _cargar,
                )
              : Column(
              children: [
                // 1.36 H-B3 (136-738): fuera la banda de sync
                // del ranking — el estado de sync se dice UNA
                // sola vez (regla de Jc), como en las pantallas
                // hermanas de análisis.
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(
                          value: false, label: Text('Histórico total')),
                      ButtonSegment(
                          value: true, label: Text('Este mes')),
                    ],
                    selected: {_esteMes},
                    onSelectionChanged: (s) {
                      // 1.36 H-B1 (136-322): guarda de
                      // selección vacía.
                      if (s.isEmpty) return;
                      setState(() {
                        _esteMes = s.first;
                        _recalcular();
                      });
                    },
                  ),
                ),
                Expanded(
                  child: _filas.isEmpty
                      // 1.25 T120 (F4-18): vacío con el
                      // componente compartido (antes un Text
                      // centrado pelado).
                      // 1.36 H-B3 (136-732): el vacío distingue
                      // «sin ventas» de «solo Casa/sin monto».
                      ? EstadoVacio(
                          icono: Icons.leaderboard_rounded,
                          titulo: 'Sin compras de servicios',
                          subtitulo: motivoRankingVacio(_todas,
                                      _filas,
                                      clientesProtegidosIds:
                                          _protegidosIds) ==
                                  'solo_casa_o_sin_monto'
                              ? 'En este período solo hay ventas '
                                  'de Cuenta a la Casa o sin monto: '
                                  'no cuentan para el ranking.'
                              : 'Cuando un cliente compre dosis, '
                                  'combos o agua, aparecerá aquí.',
                        )
                      : RefrescoIron(
                          // F2B-10: mismo gesto de refresco
                          // que Categorías.
                          onRefresh: _cargar,
                          child: ListView.builder(
                          padding: const EdgeInsets.all(AppEspacio.md),
                          itemCount: _filas.length,
                          itemBuilder: (c, i) {
                            final f = _filas[i];
                            // 1.49 (A8e-33): casts tolerantes —
                            // un conteo/monto no numérico ya no
                            // tumba la fila en el build.
                            final detalle = <String>[
                              if (((f['raciones'] as num?)?.toInt() ?? 0) > 0)
                                'Dosis: ${f['raciones']}',
                              if (((f['combos'] as num?)?.toInt() ?? 0) > 0)
                                'Dosis con agua: ${f['combos']}',
                              if (((f['aguas'] as num?)?.toInt() ?? 0) > 0)
                                'Agua: ${f['aguas']}',
                            ].join(' · ');
                            // F4-18: el podio se distingue por
                            // color (1º naranja, 2º azul, 3º
                            // ámbar) y cada fila lleva una barra
                            // proporcional a su monto contra el
                            // del primero: cuánto pesa cada uno
                            // se ve de un vistazo.
                            final maximo = _filas.isEmpty
                                ? 0.0
                                : ((_filas.first['monto'] as num?)
                                        ?.toDouble() ??
                                    0);
                            final fraccion = maximo > 0
                                ? (((f['monto'] as num?)?.toDouble() ?? 0) /
                                        maximo)
                                    .clamp(0.0, 1.0)
                                : 0.0;
                            final colorPodio = switch (i) {
                              0 => AppColores.naranja,
                              1 => AppColores.info,
                              2 => AppColores.alerta,
                              _ => null,
                            };
                            // 1.36 H-B3 (136-739): el frente del
                            // podio se resuelve por contraste —
                            // el 3º (ámbar) con blanco no se
                            // leía; naranja y ámbar llevan el
                            // grafito de marca, el azul el blanco.
                            final frentePodio = switch (i) {
                              0 => AppColores.sobreMarca,
                              1 => Colors.white,
                              2 => AppColores.sobreMarca,
                              _ => Colors.black87,
                            };
                            return Padding(
                              padding:
                                  const EdgeInsets.only(bottom: AppEspacio.sm),
                              child: Tarjeta(
                                padding: EdgeInsets.zero,
                                child: Column(
                                  children: [
                                    ListTile(
                                      leading: CircleAvatar(
                                        backgroundColor:
                                            colorPodio ??
                                                Colors.grey.shade300,
                                        foregroundColor: frentePodio,
                                        child: Text('${i + 1}',
                                            style: const TextStyle(
                                                fontWeight:
                                                    FontWeight.bold)),
                                      ),
                                      title: Text(
                                          '${f['cliente_nombre']}',
                                          style: const TextStyle(
                                              fontWeight:
                                                  FontWeight.w600)),
                                      subtitle: Text(detalle.isEmpty
                                          ? '—'
                                          : detalle),
                                      // F2B-10: el dinero NO se
                                      // encoge (fuera scaleDown):
                                      // a su tamaño, en dos líneas
                                      // si hace falta.
                                      trailing: Text(
                                          '${fmtMonto((f['monto'] as num?)?.toDouble() ?? 0)} CUP',
                                          maxLines: 2,
                                          textAlign: TextAlign.right,
                                          style: AppTexto.conTabulares(
                                              AppTexto.subtitulo.copyWith(
                                                  fontWeight:
                                                      FontWeight.bold))),
                                    ),
                                    // 1.36 H-B3 (136-739): la barra
                                    // proporcional se ANIMA hasta
                                    // su fracción (antes nacía fija).
                                    TweenAnimationBuilder<double>(
                                      tween: Tween<double>(
                                          begin: 0, end: fraccion),
                                      // UI136-07: por la guarda
                                      // de «Reducir movimiento».
                                      duration: AppMovimiento.resuelta(
                                          context, AppMovimiento.media),
                                      builder: (ctx, valorAnim, _) =>
                                          Align(
                                        alignment:
                                            Alignment.centerLeft,
                                        child: FractionallySizedBox(
                                          widthFactor: valorAnim,
                                          child: Container(
                                            height: 4,
                                            color: (colorPodio ??
                                                    AppColores
                                                        .textoSecundario(
                                                            c))
                                                .withValues(alpha: 0.55),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                          ),
                        ),
                ),
              ],
            ),
    );
  }
}
