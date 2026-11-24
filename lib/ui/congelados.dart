/// Lista de clientes congelados (v1.0.9.1).
///
/// Los clientes congelados no aparecen en las listas normales (vencidos,
/// activos), por eso necesitan su propia pantalla para poder
/// descongelarlos.
library;

import 'package:flutter/material.dart';
import '../cliente_protegido.dart';
import '../errores_sync.dart';
import '../negocio.dart';

import '../auth.dart';
import '../localdb.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'ficha.dart';
import 'widgets.dart';
import 'package:uuid/uuid.dart';
import '../app_log.dart';
import '../congelaciones_gestion.dart';
import '../tiempo.dart';

/// (1.39 G-A-61) Pausa aprobada que manda por cliente en
/// la lista de Congelados.
///
/// El espejo llega ordenado por `creadoEn` descendente
/// (leerEspejo): quedarse con la última fila escrita al
/// mapa dejaba ganadora a la aprobada MÁS VIEJA, en curso
/// o no, y el subtítulo pintaba su fecha. Regla: por
/// cliente manda la pausa EN CURSO si la hay (si hubiera
/// varias, la que termina antes); si ninguna está en
/// curso, la de fin efectivo MÁS PRÓXIMO a hoy (distancia
/// en días; sin fin conocido, la última). En empate manda
/// la primera del espejo (la más reciente por creadoEn).
Map<int, CongelacionGestion> pausasPorClienteCongelados(
    Iterable<CongelacionGestion> filas, DateTime hoy) {
  final porCliente = <int, List<CongelacionGestion>>{};
  for (final f in filas) {
    if (!f.esAprobada) continue;
    porCliente.putIfAbsent(f.clienteId, () => []).add(f);
  }
  final hoyDia = DateTime.utc(hoy.year, hoy.month, hoy.day);
  DateTime? finDia(CongelacionGestion f) {
    final fin = f.finEfectivo;
    if (fin == null) return null;
    return DateTime.utc(fin.year, fin.month, fin.day);
  }

  final out = <int, CongelacionGestion>{};
  porCliente.forEach((clienteId, lista) {
    final enCurso = [
      for (final f in lista)
        if (f.enCursoEn(hoy)) f,
    ];
    final pool = enCurso.isNotEmpty ? enCurso : lista;
    CongelacionGestion? elegida;
    int? mejorClave;
    for (final f in pool) {
      final fin = finDia(f);
      // En curso: clave = días hasta el fin (≥ 0), gana
      // el menor. Sin curso: clave = distancia absoluta
      // del fin a hoy, gana la menor. Sin fin: clave
      // infinita (solo gana si no hay otra).
      final clave = fin == null
          ? 1 << 30
          : enCurso.isNotEmpty
              ? fin.difference(hoyDia).inDays
              : fin.difference(hoyDia).inDays.abs();
      if (mejorClave == null || clave < mejorClave) {
        mejorClave = clave;
        elegida = f;
      }
    }
    if (elegida != null) out[clienteId] = elegida;
  });
  return out;
}

class CongeladosScreen extends StatefulWidget {
  const CongeladosScreen({super.key});

  @override
  State<CongeladosScreen> createState() =>
      _CongeladosScreenState();
}

class _CongeladosScreenState extends State<CongeladosScreen> {
  List<Map<String, dynamic>> _clientes = [];
  // (1.36 H-B4 136-879) pausa aprobada vigente por cliente.
  final Map<int, CongelacionGestion> _pausaPorCliente = {};
  bool _cargando = true;
  // (136-802) triestado de carga con EstadoError y reintento.
  String? _errorCarga;
  // (1.39 corr G9-02 / nº36) clientes con un «Descongelar»
  // en curso: el candado se toma ANTES del diálogo y del
  // cierre por red, para que el doble toque no duplique
  // cierres ni ops cambiar_estado.
  final Set<int> _descongelandoIds = {};
  // (1.39 corr G9-04 / nº53) contador de secuencia: una
  // carga lenta ya no publica su foto vieja sobre la que
  // una carga posterior (o el propio descongelar) trajo.
  int _seqCarga = 0;

  @override
  void initState() {
    super.initState();
    // Yunque Exhaustivo 1.35 (C-2): pantalla solo del dueño —
    // sin su sesión ni siquiera se dispara la carga (la lista
    // enseña quién está congelado y hasta cuándo).
    if (AuthService().isOwner) _cargar();
  }

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    int? seq;
    try {
      seq = await _cargarDatos();
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted) setState(() => _errorCarga = mensajeErrorAmable(e));
    } finally {
      // (1.39 corr G9-04) una carga superada no baja la
      // bandera de la carga que la sustituyó.
      if (mounted && _cargando && (seq == null || seq == _seqCarga)) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<int> _cargarDatos() async {
    final seq = ++_seqCarga;
    // (1.39 corr G9-04 / nº53) mounted ANTES del primer
    // setState: volver de la ficha con la pantalla ya
    // desmontada no toca el estado.
    if (!mounted) return seq;
    setState(() => _cargando = true);
    final todos = await LocalDb.instance.allMirror('clientes');
    if (!mounted || seq != _seqCarga) return seq;
    final congelados = todos
        .where((c) =>
            '${c['estado'] ?? 'activo'}' == 'congelado' &&
            !esVistaProtegida(c))
        .toList();
    congelados.sort(compararPorNombre);
    // (1.36 H-B4 136-879) pausas aprobadas del espejo de
    // congelaciones (si la lectura falla, la lista sigue
    // con el «Vence» de siempre).
    try {
      final esp = await CongelacionesService.instance.leerEspejo();
      if (esp.ok && mounted && seq == _seqCarga) {
        // (1.39 G-A-61) la pausa que manda por cliente la
        // elige pausasPorClienteCongelados (en curso primero;
        // si no, fin efectivo más próximo), no el orden de
        // llegada del espejo.
        _pausaPorCliente
          ..clear()
          ..addAll(
              pausasPorClienteCongelados(esp.datos, ahoraHabana()));
      }
    } catch (_) {}
    if (mounted && seq == _seqCarga) {
      setState(() {
        _clientes = congelados;
        _errorCarga = null;
        _cargando = false;
      });
    }
    return seq;
  }

  @override
  Widget build(BuildContext context) {
    // Yunque Exhaustivo 1.35 (C-2): autoprotección en el build,
    // como CongelacionesScreen — sin dueño, texto explicativo y
    // ningún dato, llegue la navegación de donde llegue (los
    // recientes de la Lupa eran la vía real).
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron(context, 'Congelados'),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'La lista de mensualidades congeladas solo la ve el '
              'dueño.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: appBarIron(context, 'Congelados'),
      // (1.39 corr G9-04 / nº53) el esqueleto solo tapa la
      // pantalla en la carga INICIAL (sin lista que
      // enseñar): un refresco con datos ya pintados no
      // desmonta la lista entera; el gesto de refresco
      // trae su propio indicador.
      body: _cargando && _clientes.isEmpty && _errorCarga == null
          ? const EstadoCargando(texto: 'Cargando congelados…')
          : _errorCarga != null
              ? EstadoError(
                  titulo: 'No se pudieron cargar los congelados',
                  detalle: _errorCarga,
                  onReintentar: () {
                    setState(() {
                      _errorCarga = null;
                      _cargando = true;
                    });
                    _cargar();
                  },
                )
              : Column(
              children: [
                const SyncBanner(),
                Expanded(
                  child: _clientes.isEmpty
                      ? const EstadoVacio(
                          icono: Icons.ac_unit_rounded,
                          titulo:
                              'No hay clientes congelados',
                          subtitulo:
                              'Desde la ficha de un cliente puedes '
                              'congelar su mensualidad para detener el '
                              'vencimiento.',
                        )
                      : RefrescoIron(
                          onRefresh: _cargar,
                          child: ListView.builder(
                            padding: const EdgeInsets.symmetric(
                                horizontal: AppEspacio.md,
                                vertical: AppEspacio.sm),
                            itemCount: _clientes.length,
                            itemBuilder: (ctx, i) {
                              final c = _clientes[i];
                              final id =
                                  (c['id'] as int?) ?? 0;
                              return Padding(
                                padding: const EdgeInsets.only(
                                    bottom: AppEspacio.sm),
                                child: Tarjeta(
                                  padding: EdgeInsets.zero,
                                  child: ListTile(
                                    // (1.36 H-B4 136-890) la
                                    // navegación vive en el
                                    // avatar y el título; la
                                    // tarjeta entera ya no
                                    // navega (Descongelar es la
                                    // acción secundaria, aparte
                                    // y confirmada).
                                    leading: InkWell(
                                      borderRadius:
                                          BorderRadius.circular(24),
                                      onTap: () => _abrirFicha(id),
                                      child: CircleAvatar(
                                        backgroundColor:
                                            AppColores.info
                                                .withValues(
                                                    alpha: 0.15),
                                        child: const Icon(
                                          Icons.ac_unit_rounded,
                                          color: AppColores.info,
                                        ),
                                      ),
                                    ),
                                    title: InkWell(
                                      onTap: () => _abrirFicha(id),
                                      child: Text(
                                        '${c['nombre'] ?? ''}',
                                        style: AppTexto.subtitulo,
                                      ),
                                    ),
                                    subtitle: Text(
                                      _subtituloPausa(c, id),
                                      style: AppTexto.secundario
                                          .copyWith(
                                        color: AppColores
                                            .textoSecundario(
                                                context),
                                      ),
                                    ),
                                    // Yunque 2.34 (D-2): el
                                    // botón solo se ofrece al
                                    // dueño (ver _descongelar).
                                    trailing: AuthService().isOwner
                                        ? TextButton.icon(
                                            icon: const Icon(
                                                Icons
                                                    .play_arrow_rounded,
                                                size: 18),
                                            label: const Text(
                                                'Descongelar'),
                                            // (1.39 corr G9-02)
                                            // fila deshabilitada
                                            // mientras su
                                            // descongelar viaja.
                                            onPressed:
                                                _descongelandoIds
                                                        .contains(id)
                                                    ? null
                                                    : () =>
                                                        _descongelar(
                                                            id,
                                                            '${c['nombre']}'),
                                          )
                                        : null,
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

  void _abrirFicha(int id) {
    Navigator.push(
      context,
      RutaIron(builder: (_) => FichaScreen(clienteId: id)),
    ).then((_) => _cargar());
  }

  /// (1.36 H-B4 136-879) «Pausa hasta …» si la congelación
  /// aprobada está en curso; si no, el «Vence …» de siempre.
  String _subtituloPausa(Map<String, dynamic> c, int id) {
    final p = _pausaPorCliente[id];
    if (p != null && p.enCursoEn(ahoraHabana())) {
      final fin = p.finEfectivo;
      if (fin != null) {
        return 'Congelación hasta ${_fmtFecha(fin.toIso8601String())}';
      }
    }
    return 'Vence: ${_fmtFecha(c['pagado_hasta'] as String?)}';
  }

  Future<void> _descongelar(int id, String nombre) async {
    // (1.39 corr G9-02 / nº36) candado por cliente tomado
    // SINCRÓNICAMENTE, antes de cualquier await (lectura
    // de pausas, diálogo, cierre por red, encolado): un
    // segundo toque mientras el primero viaja sale aquí
    // y no apila ni diálogo ni escrituras.
    if (_descongelandoIds.contains(id)) return;
    setState(() => _descongelandoIds.add(id));
    try {
      await _descongelarInterno(id, nombre);
    } finally {
      if (mounted) {
        setState(() => _descongelandoIds.remove(id));
      } else {
        _descongelandoIds.remove(id);
      }
    }
  }

  Future<void> _descongelarInterno(int id, String nombre) async {
    // Yunque 2.34 (D-2): esta vía legada encola
    // cambiar_estado, SOLO del dueño en el servidor — la
    // pantalla no tenía puerta de rol propia (la de la ficha
    // de C5-4 no la cubre). El entrenador descongela por el
    // sistema nuevo de pausas, no desde esta lista.
    if (!AuthService().isOwner) {
      if (!mounted) return;
      mostrarSnack(context,
          'Descongelar desde esta lista es solo del dueño.',
          significado: SignificadoChip.alerta);
      return;
    }
    // (1.39 G-A-57) Antes de ofrecer la vía legada, mirar
    // las pausas del cliente en el espejo, fresco: con una
    // congelación APROBADA viva, encolar solo
    // cambiar_estado dejaba la pausa aprobada en el
    // servidor y sus días se materializaban sobre un
    // cliente ya activo — esta lista decía «descongelado»
    // y la bandeja de Congelaciones la seguía enseñando
    // como aprobada. El espejo ilegible NO es «sin pausa»
    // (triestado de la casa): sin poder comprobarlo no se
    // descongela.
    final pausas =
        await CongelacionesService.instance.aprobadasDeCliente(id);
    if (!mounted) return;
    if (!pausas.ok) {
      mostrarSnack(context,
          'No se pudo comprobar si $nombre tiene una '
          'congelación aprobada. Inténtalo de nuevo.',
          significado: SignificadoChip.error);
      return;
    }
    final aprobadas = pausas.datos;
    final enCurso =
        aprobadas.any((p) => p.enCursoEn(ahoraHabana()));
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Descongelar mensualidad',
      mensaje: aprobadas.isEmpty
          ? '¿Descongelar a $nombre?\n\n'
              'Volverá a aparecer en las listas normales.'
          : enCurso
              ? '¿Descongelar a $nombre?\n\n'
                  'Tiene una congelación en curso: al '
                  'descongelar también se cierra. Los días '
                  'congelados hasta ayer se le devuelven al '
                  'sincronizar y desde hoy su mensualidad '
                  'corre normal.'
              : '¿Descongelar a $nombre?\n\n'
                  'Tiene una congelación aprobada: al '
                  'descongelar también se cierra y sus días '
                  'se le devuelven al sincronizar; si aún no '
                  'empezaba, se cancela con 0 días.',
      aceptar: aprobadas.isEmpty ? 'Descongelar' : 'Descongelar y cerrar',
      icono: Icons.play_arrow_rounded,
    );
    if (ok != true || !mounted) return;
    // Con pausa: PRIMERO el cierre por la vía oficial (la
    // misma RPC de la bandeja y de la ficha). Si el cierre
    // falla NO se encola cambiar_estado: el cliente sigue
    // congelado y la pausa viva — las dos pantallas siguen
    // de acuerdo y el dueño puede reintentar.
    if (aprobadas.isNotEmpty) {
      final cierre = await CongelacionesService.instance
          .cerrarAprobadas(aprobadas,
              cerradoPorNombre: AuthService().displayName);
      if (!cierre.ok) {
        AppLog.error('congelados', 'descongelar_cierre_fallo',
            d: '${cierre.error ?? ''}');
        if (mounted) {
          mostrarSnack(context,
              'No se pudo descongelar a $nombre. '
              '${mensajeCerrarCongelacionFallido(cierre.error)}',
              significado: SignificadoChip.error);
        }
        return;
      }
      if (!mounted) return;
    }
    // (1.36 H-B4 136-878) éxito SOLO tras confirmar ambas
    // escrituras (encolar + espejo); un fallo se dice.
    try {
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'cambiar_estado',
        payload: {
          'cliente_id': id,
          'estado': 'activo',
        },
      );
      // Actualización optimista del espejo local
      await LocalDb.instance.updateMirrorEstado(id, 'activo');
    } catch (e) {
      AppLog.error('congelados', 'descongelar_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo descongelar a $nombre: '
            '${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
      return;
    }
    if (mounted) {
      mostrarSnack(context,
          aprobadas.isEmpty
              ? '$nombre descongelado'
              : '$nombre descongelado · congelación cerrada',
          significado: SignificadoChip.exito);
      _cargar();
    }
  }

  String _fmtFecha(String? iso) {
    if (iso == null || iso.isEmpty) return '—';
    try {
      final d = DateTime.parse(iso);
      return '${d.day.toString().padLeft(2, '0')}/'
          '${d.month.toString().padLeft(2, '0')}/${d.year}';
    } catch (_) {
      return iso;
    }
  }
}
