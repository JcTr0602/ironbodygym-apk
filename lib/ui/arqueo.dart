/// v1.3.6 (ítem 1B): Arqueo de caja — liquidación del pendiente a entregar.
///
/// Solo dueño. El monto esperado se calcula SOLO sobre espejos confirmados
/// (invariante 2 de Argón: ignora ops_queue). Cada liquidación guarda
/// monto_esperado vs monto_entregado; si es parcial, el resto queda como
/// saldo de arrastre sin partir ops.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth.dart';
import '../caja_reglas.dart';
import '../diferencias_caja.dart';
import '../entrenador_identidad.dart';
import '../localdb.dart';
import '../models/pendiente.dart';
import '../negocio.dart';
import '../sync.dart';
import '../tiempo.dart'
    show ahoraHabana, fechaNegocioHabana, hoyHabanaIso, mesNegocioHabana;
import 'app_bar.dart';
import 'componentes.dart';
import 'diferencias_caja.dart';
import 'diseno.dart';
import 'primitivas.dart';
import 'hoja_dinero.dart';
import 'hoja_liquidar.dart';
import 'liquidaciones_historial.dart';
import 'recogida.dart';
import 'skeleton.dart';
import '../errores_sync.dart';
import '../app_log.dart';

/// 1.39 (Argón M3B-07): la porción de la barra del arqueo
/// POR MONEDA — antes numerador y denominador sumaban
/// CUP+USD 1:1 y un entrenador con solo USD «pesaba» como
/// si fueran CUP. La barra refleja su peso en la moneda
/// donde más pesa. PURA.
double porcionArqueo({
  required double cup,
  required double usd,
  required double totalCup,
  required double totalUsd,
}) {
  final pCup = totalCup > 0 ? cup / totalCup : 0.0;
  final pUsd = totalUsd > 0 ? usd / totalUsd : 0.0;
  return pCup > pUsd ? pCup : pUsd;
}

/// F3B-17 (1.48): un día del historial de liquidaciones
/// de un entrenador, con sus totales entregados POR
/// MONEDA (las monedas no se mezclan, como en el resto
/// del arqueo).
typedef GrupoHistorialDia = ({
  String dia,
  List<Map<String, dynamic>> filas,
  double entregadoCup,
  double entregadoUsd,
});

/// F3B-17 (1.48): agrupa el historial por DÍA DE NEGOCIO
/// habanero (fechaNegocioHabana sobre `creada_en`),
/// conservando el orden en que llega la lista (la más
/// reciente primero) y sumando lo entregado por moneda.
/// PURO: no lee espejos ni cola.
List<GrupoHistorialDia> agruparHistorialPorDia(
    List<Map<String, dynamic>> historial) {
  final orden = <String>[];
  final porDia = <String, List<Map<String, dynamic>>>{};
  for (final h in historial) {
    final dia = fechaNegocioHabana(h['creada_en']);
    if (!porDia.containsKey(dia)) {
      orden.add(dia);
      porDia[dia] = [];
    }
    porDia[dia]!.add(h);
  }
  return [
    for (final dia in orden)
      (
        dia: dia,
        filas: porDia[dia]!,
        entregadoCup: porDia[dia]!
            .where((h) => (h['moneda'] ?? 'CUP') == 'CUP')
            .fold<double>(
                0,
                (a, h) =>
                    a + ((h['monto_entregado'] as num?)?.toDouble() ?? 0)),
        entregadoUsd: porDia[dia]!
            .where((h) => (h['moneda'] ?? 'CUP') == 'USD')
            .fold<double>(
                0,
                (a, h) =>
                    a + ((h['monto_entregado'] as num?)?.toDouble() ?? 0)),
      ),
  ];
}

class ArqueoScreen extends StatefulWidget {
  /// 1.50 B8a-12 (P-GES-20): entrenador PRESELECCIONADO
  /// (telegram id) — al cargar, su detalle se abre solo:
  /// la fila de pendiente del Hub de Turnos salta AQUÍ con
  /// el entrenador ya elegido, no a la lista genérica.
  final int? entrenadorPreseleccionado;

  const ArqueoScreen({super.key, this.entrenadorPreseleccionado});

  @override
  State<ArqueoScreen> createState() => _ArqueoScreenState();
}

class _ArqueoScreenState extends State<ArqueoScreen> {
  bool _cargando = true;
  // SL-5 G07-1 · Patrón error≠vacío de la familia caja/nómina:
  // una LECTURA FALLIDA nunca se pinta como vacío tranquilo.
  // Toda pantalla de esta familia lleva su bandera de fallo:
  // si la lectura principal lanzó, se pinta EstadoError con
  // Reintentar; los textos de calma («Todo cuadrado», «Sin
  // liquidaciones», «No hay diferencias») SOLO se afirman
  // con datos leídos sin error.
  bool _falloCarga = false;
  List<Map<String, dynamic>> _entrenadores = [];
  // 1.49 (A5c-04): los totales de la banda de pendiente se
  // calculan UNA vez al asignar la lista (antes dos fold por
  // rebuild dentro de _bandaPendienteTotal).
  double _bandaCupTotal = 0;
  double _bandaUsdTotal = 0;
  // T5 (1.20): expedientes de diferencia abiertos (badge de
  // la entrada a la bandeja).
  int _difAbiertas = 0;

  /// DIN2-1-09 (1.49): alguna lectura SECUNDARIA falló
  /// en la última carga (diferencias, antigüedad o
  /// recogido sin aplicar): no se afirma «Todo
  /// cuadrado» ni se pinta badge 0 como si fuera real.
  bool _falloSecundario = false;
  // (M2-BC C3) antigüedad del pendiente por entrenador
  // (telegram_id en texto → días/nivel), de la foto canónica
  // agrupada que ya usa Pendiente.
  Map<String, EntrenadorPendiente> _antiguedad = {};
  // 1.39 (Argón M3B-03): «Recogido sin aplicar» por
  // entrenador — lo recogido en mano que aún no tiene
  // pagos que lo cubran. No es pendiente, pero debe VERSE
  // también cuando la lista de pendientes está vacía.
  List<({String nombre, double cup, double usd})> _sinAplicar =
      const [];

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() {
      _cargando = true;
      _falloCarga = false;
    });
    try {
      final lista = await entrenadoresConPendiente();
      // 1.36 H-C2 (136-641): las lecturas secundarias nacen
      // en 0/{} en cada carga: si fallan, el badge y la
      // antigüedad NO conservan el valor de la carga
      // anterior como si fuera actual.
      var difAbiertas = 0;
      var falloSecundario = false;
      try {
        difAbiertas =
            await DiferenciasCajaService.instance.conteoAbiertas();
      } catch (_) {
        falloSecundario = true;
      }
      var antiguedad = <String, EntrenadorPendiente>{};
      try {
        final agrupados =
            procesarPendientes(await pagosPendientesDetalle());
        antiguedad = {
          for (final e in agrupados) e.trainerTelegramId: e,
        };
      } catch (_) {
        falloSecundario = true;
      }
      // 1.39 (Argón M3B-03): el «Recogido sin aplicar» es
      // otra lectura secundaria (mismo criterio: si falla,
      // nace vacío, no conserva la foto anterior).
      var sinAplicar =
          const <({String nombre, double cup, double usd})>[];
      try {
        final cupMap = await recogidoSinAplicarPorEntrenador();
        final usdMap =
            await recogidoSinAplicarPorEntrenador(moneda: 'USD');
        if (cupMap.isNotEmpty || usdMap.isNotEmpty) {
          final nombres = await nombresCanonEntrenadores();
          final tids = {...cupMap.keys, ...usdMap.keys}.toList()
            ..sort();
          sinAplicar = [
            for (final t in tids)
              (
                nombre: (nombres[t] ?? '').isNotEmpty
                    ? nombres[t]!
                    : 'Entrenador',
                cup: cupMap[t] ?? 0,
                usd: usdMap[t] ?? 0,
              ),
          ];
        }
      } catch (_) {
        falloSecundario = true;
      }
      if (mounted) {
        setState(() {
          _entrenadores = lista;
          _bandaCupTotal = lista.fold<double>(
              0, (s, e) => s + (e['cup'] as num).toDouble());
          _bandaUsdTotal = lista.fold<double>(
              0, (s, e) => s + (e['usd'] as num).toDouble());
          _falloSecundario = falloSecundario;
          _difAbiertas = difAbiertas;
          _antiguedad = antiguedad;
          _sinAplicar = sinAplicar;
          _cargando = false;
        });
        // 1.50 B8a-12: con la lista ya pintada, la
        // preselección abre el detalle del entrenador.
        _consumirPreseleccion();
      }
    } catch (e) {
      // SL-5 G07-1: el fallo de la lectura principal NO es
      // «nadie debe nada»: queda marcado y se pinta como
      // error con Reintentar, nunca como «Todo cuadrado».
      AppLog.error('arqueo', 'carga_fallo', d: '$e');
      if (mounted) {
        setState(() {
          _falloCarga = true;
          _cargando = false;
        });
      }
    }
  }

  // 1.50 (A5c-12): guarda anti-doble-toque de la vía
  // manual de recuperación.
  bool _sincronizando = false;

  /// 1.50 B8a-12: la preselección se consume UNA vez (la
  /// primera carga que la encuentra); las recargas al
  /// volver del detalle no la reabren en bucle.
  bool _preseleccionConsumida = false;

  /// 1.50 B8a-12: si la preselección nombra a un
  /// entrenador de la lista cargada, abre su detalle.
  void _consumirPreseleccion() {
    final tid = widget.entrenadorPreseleccionado;
    if (tid == null || _preseleccionConsumida) return;
    for (final e in _entrenadores) {
      if ((e['telegram_id'] as num?)?.toInt() == tid) {
        _preseleccionConsumida = true;
        final nombre = '${e['nombre']}';
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          Navigator.of(context)
              .push(
                RutaIron(
                  builder: (_) => DetalleArqueoScreen(
                      telegramId: tid, nombre: nombre),
                ),
              )
              .then((_) {
            if (mounted) _cargar();
          });
        });
        return;
      }
    }
  }

  Future<void> _sincronizar() async {
    if (_sincronizando) return;
    _sincronizando = true;
    try {
      // 1.34 Campo 2 (P-7): regla de Jc — fresco (≤10 min)
      // solo relee lo local; viejo baja el alcance primero.
      if (!await SyncEngine.instance.datosFrescos()) {
        await SyncEngine.instance.sincronizarScope('arqueo');
      }
      if (!mounted) return;
      await _cargar();
    } catch (e) {
      // 1.50 (A5c-12): con conexión inestable el fallo ya
      // no es mudo: bitácora y aviso visible.
      AppLog.error('arqueo', 'sincronizar_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo bajar el arqueo: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      _sincronizando = false;
    }
  }

  /// 1.39 (Argón M3B-03): la sección «Recogido sin
  /// aplicar» — dinero que el dueño YA tiene en mano y
  /// que aún no tiene pagos que lo cubran. Sin ella, con
  /// la lista de pendientes vacía la pantalla afirmaba
  /// «Todo cuadrado» y el exceso quedaba invisible.
  Widget _bloqueSinAplicar() {
    if (_sinAplicar.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
      child: Tarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Recogido sin aplicar',
                style: AppTexto.subtitulo),
            const SizedBox(height: AppEspacio.xs),
            Text(
              'Ya está en tu mano: se descuenta solo cuando '
              'cada entrenador sincronice sus pagos.',
              style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context)),
            ),
            const SizedBox(height: AppEspacio.sm),
            for (final s in _sinAplicar)
              Padding(
                padding:
                    const EdgeInsets.only(bottom: AppEspacio.xs),
                child: Row(
                  children: [
                    Expanded(
                        child: Text(s.nombre,
                            style: AppTexto.cuerpo)),
                    if (s.cup > 0.01)
                      Text('${fmtMonto(s.cup)} CUP',
                          style: AppTexto.cuerpo.copyWith(
                              fontWeight: FontWeight.w600)),
                    if (s.cup > 0.01 && s.usd > 0.01)
                      const Text(' + '),
                    if (s.usd > 0.01)
                      Text('${fmtMonto(s.usd)} USD',
                          style: AppTexto.cuerpo.copyWith(
                              fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// DES-NE-08: enlace-puerta compacto (icono, texto,
  /// contador opcional y chevron) de la fila de puertas
  /// bajo el título del arqueo.
  /// 1.40 (ADJ-SISG-01): la banda grafito protagonista
  /// del Arqueo — el total pendiente por liquidar (la
  /// cifra que el dueño va a recoger) en display naranja
  /// tabular, sumado de la misma lista de entrenadores
  /// que la pantalla detalla debajo. El USD acompaña
  /// solo si hay pendiente en USD.
  Widget _bandaPendienteTotal() {
    // A5c-04: totales precalculados al asignar _entrenadores.
    final cupTotal = _bandaCupTotal;
    final usdTotal = _bandaUsdTotal;
    // Corrección ronda 3 (Neon, gestion-tipo-sis): la
    // banda se monta DENTRO de la lista (ver el builder):
    // el margen lo pone la propia lista, no la banda.
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppEspacio.lg),
      decoration: BoxDecoration(
        color: AppColores.grafitoTactico,
        borderRadius: BorderRadius.circular(AppRadio.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('PENDIENTE POR LIQUIDAR',
              style: AppTexto.cabeceraPanel
                  .copyWith(color: AppColores.textoSobreOscuroSuave)),
          const SizedBox(height: AppEspacio.xs),
          // F2C-01 (1.48): el héroe es la moneda CON saldo.
          // Solo USD -> el USD manda en `display` y no nace
          // la línea «0 CUP»; sin saldo en ninguna moneda se
          // dice en palabras, no con un cero protagonista.
          if (cupTotal > 0) ...[
            Text('${fmtMonto(cupTotal)} CUP',
                style: AppTexto.display
                    .copyWith(color: AppColores.naranja)),
            if (usdTotal > 0)
              Text('${fmtMonto(usdTotal)} USD',
                  style: AppTexto.displayPequeno
                      .copyWith(color: AppColores.naranja)),
          ] else if (usdTotal > 0)
            Text('${fmtMonto(usdTotal)} USD',
                style: AppTexto.display
                    .copyWith(color: AppColores.naranja))
          else
            Text('Sin pendiente por liquidar',
                style: AppTexto.displayPequeno
                    .copyWith(color: AppColores.textoSobreOscuro)),
        ],
      ),
    );
  }

  /// F3B-17 (1.48): cabecera del bloque ÚNICO «pendiente
  /// de resolver» de la caja: héroe, esta cabecera y debajo
  /// todo lo que espera acción (recogido sin aplicar y
  /// entrenadores con pendiente), sin dos bloques sueltos
  /// compitiendo. Solo nace si hay algo que resolver
  /// (cáscara honesta: grupos solo con conteo > 0).
  Widget _cabeceraPendienteResolver() {
    final partes = <String>[
      '${_entrenadores.length} entrenador'
          '${_entrenadores.length == 1 ? '' : 'es'} con pendiente',
      if (_sinAplicar.isNotEmpty)
        '${_sinAplicar.length} con recogido sin aplicar',
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Text('Pendiente de resolver · ${partes.join(' · ')}',
          style: AppTexto.subtitulo),
    );
  }

  Widget _enlacePuerta({
    required IconData icono,
    required String texto,
    int? contador,
    required VoidCallback alTocar,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadio.md),
      onTap: alTocar,
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.xs, vertical: AppEspacio.sm),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icono,
                color: AppColores.textoSecundario(context), size: 20),
            const SizedBox(width: AppEspacio.xs),
            // 1.40 (ADJ-SISG-06): el texto del enlace CEDE
            // con elipsis antes de sacar la fila del Wrap
            // a escala grande.
            Flexible(
              child: Text(texto,
                  style: AppTexto.cuerpo,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ),
            if (contador != null) ...[
              const SizedBox(width: AppEspacio.xs),
              ContadorBadge(numero: contador),
            ],
            const Icon(Icons.chevron_right_rounded, size: 18),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Arqueo del día'),
        body: const Center(
            child: Text('Solo el dueño puede ver el arqueo de caja.')),
      );
    }
    return Scaffold(
      appBar: appBarIron(
        'Arqueo del día',
        acciones: [
          IconButton(
            // SL-5 G07-3: el nombre dice el hecho real —
            // baja el alcance del arqueo si está viejo y
            // relee (vocabulario del Centro de Sync).
            tooltip: 'Bajar cambios del arqueo',
            icon: const Icon(Icons.sync_rounded),
            onPressed: _sincronizar,
          ),
        ],
      ),
      body: Column(
        children: [
          // SL-5 G07-2: fuera la banda de SyncBanner de esta
          // pantalla — la sync se dice UNA sola vez en la
          // cáscara/pilar (uso retirado; lo anota GC-2).
          // DES-NE-08 (aprobada por Jc 2026-11-21): las dos
          // puertas dejan de ser tarjetas permanentes sobre
          // la lista y forman UNA fila de dos enlaces
          // compactos bajo el título (~70 dp ganados para
          // la lista, que es el protagonista). «Diferencias
          // de caja» conserva su criterio: solo sale con
          // expedientes abiertos (T5/SL-5: en cero no se
          // pinta); «Últimas liquidaciones» (M2-BC B5) es la
          // vista única de liquidaciones.
          Padding(
            padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                AppEspacio.xs, AppEspacio.lg, 0),
            // ARGON-RESTO-C (C3): la fila es un Wrap, no un
            // Row — con diferencias abiertas, los dos
            // enlaces suman ~451 dp y a 360 dp el Row
            // desbordaba y recortaba «Últimas
            // liquidaciones». El Wrap los baja a una
            // segunda línea cuando no caben.
            child: Wrap(
              spacing: AppEspacio.md,
              runSpacing: AppEspacio.xs,
              children: [
                if (_difAbiertas > 0)
                  _enlacePuerta(
                    icono: Icons.folder_open_rounded,
                    texto: 'Diferencias de caja',
                    contador: _difAbiertas,
                    alTocar: () async {
                      await Navigator.of(context).push(
                        RutaIron(
                          builder: (_) =>
                              const DiferenciasCajaScreen(),
                        ),
                      );
                      _cargar();
                    },
                  ),
                _enlacePuerta(
                  icono: Icons.receipt_long_rounded,
                  texto: 'Últimas liquidaciones',
                  alTocar: () async {
                    await Navigator.of(context).push(
                      RutaIron(
                        builder: (_) =>
                            const LiquidacionesHistorialScreen(),
                      ),
                    );
                    _cargar();
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: RefrescoIron(
              onRefresh: _cargar,
              child: CruceEstados(
                // Corrección A1-D4: fundido esqueleto→contenido
                // con el cruce de la casa (antes, ternario seco).
                estado: _cargando ? 'cargando' : 'contenido',
                child: _cargando
                    // (M2-BC C5) esqueleto estructural en vez
                    // del spinner genérico.
                    ? const SkeletonArqueo()
                    : _falloCarga
                      // SL-5 G07-1: fallo de lectura ≠ vacío:
                      // error con Reintentar, jamás la calma.
                      ? ListView(
                          children: [
                            EstadoError(
                              titulo: 'No se pudo leer el arqueo',
                              detalle: 'Puede que haya pendiente '
                                  'sin mostrar. Revisa la conexión '
                                  'y reintenta.',
                              onReintentar: _cargar,
                            ),
                          ],
                        )
                      : _entrenadores.isEmpty
                      ? ListView(
                          children: [
                            // 1.36 H-B2 (136-642): el vacío con
                            // el componente de la casa.
                            EstadoVacio(
                              icono: Icons.check_circle_outline_rounded,
                              // DIN2-1-09: con una lectura
                              // secundaria fallida no se
                              // afirma el cuadre.
                              // 20×20 T3 · S06-06: tampoco se
                              // afirma «Todo cuadrado» con el
                              // bloque de exceso sin aplicar
                              // presente en la misma pantalla
                              // — el titular habla solo de
                              // pendientes de cobro entonces.
                              titulo: _falloSecundario
                                  ? 'Nada pendiente en la lectura '
                                      'principal.'
                                  : _sinAplicar.isNotEmpty
                                      ? 'Nada pendiente de cobro.'
                                      : 'Nada pendiente. Todo cuadrado.',
                              subtitulo: _falloSecundario
                                  ? 'Parte de los datos no se '
                                      'pudo leer (diferencias o '
                                      'recogido sin aplicar): '
                                      'reintenta antes de dar el '
                                      'día por cuadrado.'
                                  : _sinAplicar.isNotEmpty
                                      ? 'Abajo queda lo recogido '
                                          'sin aplicar: ya está en '
                                          'tu mano y se descuenta '
                                          'cuando sincronice sus '
                                          'pagos.'
                                      : 'El esperado se calcula '
                                          'solo sobre datos confirmados '
                                          'por el servidor.',
                            ),
                            // 1.39 (Argón M3B-03): el exceso
                            // se ve TAMBIÉN sin pendientes.
                            _bloqueSinAplicar(),
                          ],
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(AppEspacio.lg),
                          // Corrección ronda 3 (Neon,
                          // gestion-tipo-sis): la banda grafito
                          // del total (ADJ-SISG-01) abre la
                          // LISTA como su primer ítem — antes
                          // vivía fija en la columna exterior,
                          // robando alto permanente a la lista
                          // y fuera del gesto de refresco, a
                          // diferencia de Nómina y Panel.
                          itemCount: 2 +
                              _entrenadores.length +
                              (_sinAplicar.isNotEmpty ? 1 : 0),
                          itemBuilder: (_, i) {
                            if (i == 0) {
                              return Padding(
                                padding: const EdgeInsets.only(
                                    bottom: AppEspacio.lg),
                                child: _bandaPendienteTotal(),
                              );
                            }
                            // F3B-17 (1.48): la cabecera del
                            // bloque único «pendiente de
                            // resolver», tras el héroe.
                            if (i == 1) {
                              return _cabeceraPendienteResolver();
                            }
                            // F2C-02 (1.48): «Recogido sin
                            // aplicar» va JUNTO a los
                            // pendientes, tras la banda, no
                            // enterrado al final de la lista.
                            if (i == 2 && _sinAplicar.isNotEmpty) {
                              return Padding(
                                padding: const EdgeInsets.only(
                                    bottom: AppEspacio.lg),
                                child: _bloqueSinAplicar(),
                              );
                            }
                            final e = _entrenadores[
                                i - (_sinAplicar.isNotEmpty ? 3 : 2)];
                            // 1.50 (A5c-11): parseo tolerante
                            // en build — un null/String en una
                            // fila a medio sincronizar ya no
                            // lanza TypeError fuera del try de
                            // _cargar (pantalla en rojo).
                            final cup =
                                (e['cup'] as num?)?.toDouble() ?? 0;
                            final usd =
                                (e['usd'] as num?)?.toDouble() ?? 0;
                            // (M2-BC C3) porción del total a
                            // recoger que le toca a este
                            // entrenador y color por antigüedad
                            // de su día más viejo sin entregar.
                            // 1.39 (Argón M3B-07): por moneda
                            // (porcionArqueo), sin sumar
                            // CUP+USD 1:1.
                            // 1.50 (A5c-11): los totales de la
                            // banda precalculados en _cargar,
                            // no dos fold O(N) por fila.
                            final totalCup = _bandaCupTotal;
                            final totalUsd = _bandaUsdTotal;
                            final porcion = porcionArqueo(
                                cup: cup,
                                usd: usd,
                                totalCup: totalCup,
                                totalUsd: totalUsd);
                            final ant =
                                _antiguedad['${e['telegram_id']}'];
                            final nivel = ant?.nivelAlertaMax ?? 0;
                            final diasViejo = ant?.diasMasViejo ?? 0;
                            final colorAntiguedad = nivel == 2
                                ? AppColores.error
                                : nivel == 1
                                    ? AppColores.alerta
                                    : AppColores.exito;
                            final nombre = '${e['nombre']}';
                            return Padding(
                              padding:
                                  const EdgeInsets.only(bottom: AppEspacio.sm),
                              // 136-642: la tarjeta se anuncia
                              // con su resumen (nombre y
                              // pendientes) a los lectores.
                              child: Semantics(
                                button: true,
                                label: '$nombre'
                                    '${cup > 0 ? ', ${fmtMonto(cup)} CUP pendientes' : ''}'
                                    '${usd > 0 ? ', ${fmtMonto(usd)} USD pendientes' : ''}',
                                child: Tarjeta(
                                onTap: () async {
                                  await Navigator.of(context).push(
                                    RutaIron(
                                      // 20×20 T2 · S06-08:
                                      // la tarjeta solo-USD
                                      // abre el detalle en
                                      // USD, no en CUP.
                                      builder: (_) => DetalleArqueoScreen(
                                        telegramId: e['telegram_id'] as int,
                                        nombre: nombre,
                                        monedaInicial:
                                            cup > 0 ? 'CUP' : 'USD',
                                      ),
                                    ),
                                  );
                                  _cargar();
                                },
                                child: Row(
                                  children: [
                                    CircleAvatar(
                                      backgroundColor: AppColores
                                          .naranja
                                          .withValues(alpha: 0.15),
                                      child: Text(
                                        nombre.isNotEmpty
                                            ? nombre[0].toUpperCase()
                                            : '?',
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: AppColores.naranja),
                                      ),
                                    ),
                                    const SizedBox(width: AppEspacio.sm),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(nombre,
                                              style: AppTexto.subtitulo),
                                          if (cup > 0)
                                            Text(
                                                '${fmtMonto(cup)} CUP pendientes',
                                                style: const TextStyle(
                                                    fontWeight:
                                                        FontWeight.w600)),
                                          if (usd > 0)
                                            Text(
                                                '${fmtMonto(usd)} USD pendientes',
                                                style: const TextStyle(
                                                    fontWeight:
                                                        FontWeight.w600)),
                                          if (diasViejo > 0) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              'Día más viejo: hace $diasViejo día${diasViejo == 1 ? '' : 's'}',
                                              style: AppTexto.metadato.copyWith(
                                                  color: colorAntiguedad,
                                                  fontWeight:
                                                      FontWeight.w600),
                                            ),
                                          ],
                                          const SizedBox(height: 6),
                                          ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(4),
                                            // 136-642: la porción
                                            // crece animada.
                                            child: TweenAnimationBuilder<
                                                double>(
                                              tween: Tween<double>(
                                                  begin: 0,
                                                  end: porcion.clamp(
                                                      0.0, 1.0)),
                                              duration:
                                                  AppMovimiento
                                                      .resuelta(
                                                          context,
                                                          AppMovimiento
                                                              .media),
                                              builder:
                                                  (ctx, fraccion, _) =>
                                                      LinearProgressIndicator(
                                                value: fraccion,
                                                minHeight: 5,
                                                backgroundColor:
                                                    AppColores.borde(
                                                            context)
                                                        .withValues(
                                                            alpha: 0.3),
                                                valueColor:
                                                    AlwaysStoppedAnimation<
                                                            Color>(
                                                        colorAntiguedad),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const Icon(Icons.chevron_right_rounded),
                                  ],
                                ),
                                ),
                              ),
                            );
                          },
                        ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Detalle de un entrenador: esperado confirmado, historial y formulario
/// de liquidación.
class DetalleArqueoScreen extends StatefulWidget {
  final int telegramId;
  final String nombre;

  // 20×20 T2 · S06-08: moneda con la que abre el detalle.
  // La tarjeta solo-USD de la lista lo abre en USD; sin
  // esto el detalle nacía siempre en CUP y la cifra que
  // el dueño tocó no era la que veía.
  final String monedaInicial;

  const DetalleArqueoScreen(
      {required this.telegramId,
      required this.nombre,
      this.monedaInicial = 'CUP'});

  @override
  State<DetalleArqueoScreen> createState() => _DetalleArqueoScreenState();
}

class _DetalleArqueoScreenState extends State<DetalleArqueoScreen>
    with WidgetsBindingObserver {
  bool _cargando = true;
  // SL-5 G07-1: patrón error≠vacío (ver ArqueoScreen): si
  // la lectura del detalle falla, no se afirma «Sin
  // liquidaciones» ni un pendiente de 0: se pinta el error.
  bool _falloCarga = false;
  bool _falloExpedientes = false;
  bool _liquidando = false;
  double _cup = 0;
  double _usd = 0;
  // 1.25 T05: totales canónicos (con la cola) del resumen
  // reconciliado; _cup/_usd son el confirmado (espejo).
  double _cupTotal = 0;
  double _usdTotal = 0;
  // 1.39 (Argón M3B-03): «Recogido sin aplicar» de ESTE
  // entrenador, por moneda — el detalle era una de las
  // superficies que no lo enseñaba en ninguna parte.
  double _sinAplicarCup = 0;
  double _sinAplicarUsd = 0;
  // 1.50 (A5c-10): la lectura secundaria de «recogido sin
  // aplicar» falló en la última carga — no se pinta 0 como
  // verificado: se avisa de dato incompleto (patrón
  // falloSecundario de la lista, DIN2-1-09 extendido).
  bool _falloSinAplicar = false;
  String _moneda = 'CUP';
  List<Map<String, dynamic>> _historial = [];
  // 1.49 (A5c-03): los grupos por día del historial se
  // calculan UNA vez en _cargar (antes agruparHistorialPorDia
  // corría dentro del build, en cada rebuild).
  List<GrupoHistorialDia> _gruposHistorial = [];
  // F3B-17 (1.48): días del historial plegados por el
  // dueño (la cabecera del día queda con su total).
  final Set<String> _diasColapsados = {};
  // T5 (1.20): expedientes por liquidación (chip o botón
  // «Abrir expediente» en el historial).
  Map<String, Map<String, dynamic>> _expedientes = {};
  // Yunque R4-M7-1: liquidaciones con la apertura de
  // expediente en vuelo (doble toque no abre dos veces;
  // el servicio además lo impide en la cola).
  final Set<String> _abriendoExpediente = {};
  // (M2-BC B2/C4) UUID de la liquidación de la moneda
  // elegida que sigue EN COLA en este teléfono: mientras
  // exista, la tarjeta lleva el sello «Liquidado» y el
  // panel de acciones (resumen B1 + Deshacer B2).
  String? _uuidEnCola;
  // 20×20 T3 · S06-13: la última comprobación de la
  // cola/resumen FALLÓ — el «sin cola» pintado no es
  // un hecho verificado y la pantalla lo dice.
  bool _enColaSinComprobar = false;
  // (M2-BC B1) resumen de la última liquidación de la
  // moneda elegida, para enviarlo por WhatsApp; se compone
  // al liquidar y se persiste en meta para sobrevivir a
  // la recarga de la pantalla.
  String? _resumenReciente;
  // 20×20 T3 · S06-14: copia EN MEMORIA del resumen
  // cuando persistirlo falló (con su moneda): sostiene
  // las acciones de compartir durante la sesión.
  String? _resumenMemoria;
  String? _resumenMemoriaMoneda;

  /// DIN2-1-11 (1.49): la moneda DE la liquidación en
  /// cola que muestran el sello y el resumen (capturada
  /// con el uuid): el diálogo de deshacer nombra ESTA,
  /// no la moneda que el selector tenga ahora.
  String? _monedaEnCola;

  /// 20×20 T2 · S06-12: hay una liquidación USD en cola
  /// en este teléfono (sonda de cada carga). Mantiene
  /// vivo el selector y frena el autoflip aunque el
  /// pendiente confirmado USD sea 0: su panel solo se
  /// alcanza en su moneda.
  bool _hayColaUsd = false;

  /// 20×20 T2 · S06-22: la nota de la liquidación es
  /// ocasional — su campo va plegado tras «Añadir nota»
  /// en vez de ocupar un campo permanente entre el
  /// importe y el botón Liquidar.
  bool _notaAbierta = false;
  final _entregadoCtrl = TextEditingController();
  final _notaCtrl = TextEditingController();
  // 1.50 (A5c-23, ADJ-150-09): lo tecleado se guarda POR
  // MONEDA también en el Detalle (ya existía en
  // HojaLiquidar y en el diálogo de recogida): cambiar
  // CUP/USD y volver ya no pisa el parcial contado con
  // el esperado de la otra moneda.
  final Map<String, String> _tecleadoPorMoneda = {};
  // Yunque 1.37 (B-02): escucha del motor de sync — la misma
  // vía que usa la Cola (statusStream, refresco al quedar el
  // motor en reposo). Sin polling.
  StreamSubscription<SyncStatus>? _syncSub;

  @override
  void initState() {
    super.initState();
    // 20×20 T2 · S06-08: la moneda inicial la dice quien
    // abre (la guarda de siempre la corrige tras cargar
    // si esa moneda queda sin pendiente).
    _moneda = widget.monedaInicial;
    WidgetsBinding.instance.addObserver(this);
    // B-02: el sello «EN COLA» era una foto (solo se
    // recalculaba en _cargar o al cambiar de moneda): si la
    // sync confirmaba la liquidación con esta pantalla
    // abierta, el sello y el panel «Deshacer» quedaban
    // pintados sobre una liquidación ya confirmada. Al
    // terminar cada ciclo de sync se re-verifica la cola
    // ANTES de repintar: _refrescarEnCola relee la cola viva
    // y, si la op ya se aplicó, el sello y el panel no nacen.
    _syncSub = SyncEngine.instance.statusStream.listen((s) {
      if (s.phase == SyncPhase.idle && mounted) {
        unawaited(_refrescarEnCola());
      }
    });
    _cargar();
  }

  /// B-02: al volver la app a primer plano (el push pudo
  /// confirmar mientras Jc estaba en otra app), la foto del
  /// sello se refresca igual que al terminar un ciclo.
  /// DIN2-1-08 (1.49): la próxima carga viene de una
  /// reanudación (volver de WhatsApp / del bloqueo): el
  /// conteo tecleado se preserva, como ya hace la hoja
  /// de mostrador (DIN-A-08); el Detalle no heredó la
  /// cura y re-sembraba el esperado entero.
  bool _preservarConteo = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _preservarConteo = true;
      // F2C-02 (1.48): al volver a primer plano se recalcula
      // el detalle ENTERO (_cup/_usd/_historial), no solo el
      // sello en-cola: la sync pudo confirmar en segundo
      // plano y las cifras viejas quedaban pintadas.
      unawaited(_cargar());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _syncSub?.cancel();
    _entregadoCtrl.dispose();
    _notaCtrl.dispose();
    super.dispose();
  }

  // 1.50 (A5c-14, ADJ-150-09 acotada): token de
  // generación de _cargar del Detalle — una carga vieja
  // que aterriza tarde no pisa la foto (ni el conteo
  // preservado) de la carga vigente.
  int _genCarga = 0;

  double get _esperado => _moneda == 'USD' ? _usd : _cup;

  // 1.25 T05: el total canónico (con la cola) de la moneda
  // elegida, para el puente con las demás pantallas.
  double get _totalMoneda => _moneda == 'USD' ? _usdTotal : _cupTotal;

  Future<void> _cargar() async {
    final gen = ++_genCarga;
    setState(() {
      _cargando = true;
      _falloCarga = false;
    });
    try {
      // 1.25 T05: el resumen reconciliado (única función):
      // _cup/_usd siguen siendo el CONFIRMADO (base de la
      // liquidación) y los totales quedan para el puente.
      final pend = await resumenPendienteEntrega(widget.telegramId);
      final hist = await liquidacionesDeEntrenador(widget.telegramId);
      // 1.36 H-C2 (136-641): igual que en la lista — si la
      // lectura de expedientes falla, no se pintan los de
      // la carga anterior como actuales.
      // DIN2-1-09: si la lectura de expedientes falla,
      // se CONSERVA la foto anterior (antes el mapa
      // vacío volvía a ofrecer «Abrir expediente» para
      // liquidaciones que ya lo tienen) y se marca el
      // fallo para avisarlo.
      var exps = _expedientes;
      var falloExpedientes = false;
      try {
        exps = await DiferenciasCajaService.instance
            .porLiquidacion();
      } catch (_) {
        falloExpedientes = true;
      }
      // 20×20 T2 · S06-12: ¿hay una liquidación USD EN
      // COLA aunque el pendiente confirmado USD sea 0?
      // Sin esta sonda, el autoflip USD→CUP y el selector
      // gateado por _usd > 0 dejaban ese panel inalcanzable:
      // la op seguía en el teléfono sin pantalla que la
      // enseñara ni la deshiciera.
      var hayColaUsd = _hayColaUsd;
      try {
        hayColaUsd =
            await uuidLiquidacionEnCola(widget.telegramId, 'USD') !=
                null;
      } catch (_) {
        // Sin sonda, manda la foto anterior (como los
        // expedientes arriba).
      }
      // A5c-14: si una carga más nueva ya arrancó, esta
      // respuesta es vieja: no se aplica ni su foto ni
      // su siembra del entregado.
      if (!mounted || gen != _genCarga) return;
      if (mounted) {
        setState(() {
          _cup = pend.cupConfirmado;
          _usd = pend.usdConfirmado;
          _hayColaUsd = hayColaUsd;
          _cupTotal = pend.cupTotal;
          _usdTotal = pend.usdTotal;
          _historial = hist;
          _gruposHistorial = agruparHistorialPorDia(hist);
          _expedientes = exps;
          _falloExpedientes = falloExpedientes;
          _cargando = false;
          // 1.39 (Argón M3B-07): la corrección de moneda
          // era de un solo sentido — con pendiente SOLO
          // en USD la pantalla nacía en CUP enseñando 0.
          if (_moneda == 'CUP' && _cup <= 0 && _usd > 0) {
            _moneda = 'USD';
          }
          // S06-12: con una liquidación USD en cola, NO se
          // abandona el USD — su panel vive en esa moneda.
          if (_moneda == 'USD' && _usd <= 0 && !_hayColaUsd) {
            _moneda = 'CUP';
          }
          if (_preservarConteo) {
            // DIN2-1-08: lo tecleado manda en la recarga
            // por reanudación; solo se siembra en carga
            // inicial o tras liquidar/deshacer.
            _preservarConteo = false;
          } else {
            _entregadoCtrl.text =
                _esperado > 0 ? _fmtEntregado(_esperado) : '';
          }
        });
      }
    } catch (e) {
      // SL-5 G07-1: fallo de lectura ≠ historial vacío.
      AppLog.error('arqueo', 'detalle_carga_fallo', d: '$e');
      if (mounted && gen == _genCarga) {
        setState(() {
          _falloCarga = true;
          _cargando = false;
        });
      } else {
        return;
      }
    }
    // 1.39 (Argón M3B-03): el «Recogido sin aplicar» de
    // este entrenador — lectura secundaria: si falla, la
    // línea simplemente no nace; no tumba el detalle.
    try {
      // 1.49 (A5c-05): la lectura compartida del par de mapas.
      final r = await recogidoSinAplicarDe(widget.telegramId);
      if (mounted && gen == _genCarga) {
        setState(() {
          _sinAplicarCup = r.cup;
          _sinAplicarUsd = r.usd;
          _falloSinAplicar = false;
        });
      }
    } catch (e) {
      // 1.50 (A5c-10): antes el catch mudo dejaba 0 como si
      // fuera real y la sección simplemente no nacía.
      AppLog.error('arqueo', 'detalle_sin_aplicar_fallo', d: '$e');
      if (mounted && gen == _genCarga) {
        setState(() => _falloSinAplicar = true);
      }
    }
    unawaited(_refrescarEnCola());
  }

  /// (M2-BC B2/C4) refresca el estado «liquidación en cola»
  /// de la moneda elegida (sello, resumen y Deshacer).
  /// Yunque 1.37 (B-02): es la compuerta de pintura del panel
  /// — el uuid se relee de la cola viva en cada refresco
  /// (carga, moneda, fin de ciclo de sync y regreso a primer
  /// plano), así que una liquidación ya confirmada nunca
  /// llega a pintarse con sello ni con «Deshacer».
  /// 1.36 H-C2 (136-639): la moneda se CAPTURA al llamar y
  /// el resultado solo se aplica si sigue siendo la moneda
  /// vigente: dos refrescos solapados tras un cambio de
  /// moneda no pintan el sello de la moneda equivocada.
  Future<void> _refrescarEnCola([String? moneda]) async {
    final m = moneda ?? _moneda;
    // DIN2-1-11: la lectura de la cola también puede
    // fallar: sin captura, la excepción dejaba el sello
    // viejo pintado para siempre.
    // 20×20 T3 · S06-13: el fallo de CUALQUIERA de las
    // dos lecturas queda marcado — asignar null sin más
    // pintaba un falso «sin cola» (sin sello ni
    // acciones, indistinguible de no tener liquidación).
    var sinComprobar = false;
    String? uuid;
    try {
      uuid = await uuidLiquidacionEnCola(widget.telegramId, m);
    } catch (e) {
      // 1.50 (A5c-13): el fallo queda en bitácora (antes el
      // sello viejo quedaba pintado sin rastro del porqué).
      AppLog.error('arqueo', 'refrescar_en_cola_fallo', d: '$e');
      uuid = null;
      sinComprobar = true;
    }
    String? resumen;
    try {
      resumen = await LocalDb.instance
          .getMeta('resumen_liq_${widget.telegramId}_$m');
    } catch (e) {
      AppLog.error('arqueo', 'resumen_en_cola_fallo', d: '$e');
      sinComprobar = true;
    }
    // 20×20 T3 · S06-14: si persistir el resumen falló
    // al liquidar, manda la copia EN MEMORIA de esta
    // sesión — las acciones de WhatsApp/copiar nacen
    // igual, en vez de no nacer nunca.
    resumen ??=
        (_resumenMemoriaMoneda == m ? _resumenMemoria : null);
    if (mounted && m == _moneda) {
      setState(() {
        _uuidEnCola = uuid;
        _resumenReciente = resumen;
        _monedaEnCola = uuid == null ? null : m;
        _enColaSinComprobar = sinComprobar;
      });
    }
  }

  /// (M2-BC B1) abre WhatsApp con el resumen de la
  /// liquidación para enviárselo al entrenador (sin número
  /// fijo: el dueño elige su chat; el espejo de usuarios no
  /// trae un teléfono fiable del entrenador).
  Future<void> _enviarResumen() async {
    final r = _resumenReciente;
    if (r == null) return;
    final uri =
        Uri.parse('https://wa.me/?text=${Uri.encodeComponent(r)}');
    // 1.36 H-B1 (136-320): bool comprobado, con la
    // alternativa que ya existe (copiar el resumen).
    final ok =
        await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      mostrarSnack(context,
          'No se pudo abrir WhatsApp: copia el resumen y pégalo allí.',
          significado: SignificadoChip.alerta);
    }
  }

  /// (M2-BC B1) copia el resumen al portapapeles.
  Future<void> _copiarResumen() async {
    final r = _resumenReciente;
    if (r == null) return;
    await Clipboard.setData(ClipboardData(text: r));
    if (!mounted) return;
    mostrarSnack(context, 'Resumen copiado, pégalo en WhatsApp');
  }

  /// Corrección A3-D2 (auditorías 1.28): guarda de vuelo
  /// del deshacer en cola — sin ella, un doble toque
  /// lanzaba dos deshacerLiquidacion: la primera deshacía
  /// y la segunda, al no encontrar la op, enseñaba el
  /// FALSO «ya sincronizó» tras un deshacer correcto.
  bool _deshaciendo = false;

  /// (M2-BC B2) Deshacer desde el panel «en cola» (la misma
  /// vía que la barra de aviso): solo si la op sigue en el
  /// teléfono; si ya sincronizó, se dice y no se toca nada.
  Future<void> _deshacerEnCola() async {
    if (_deshaciendo) return;
    final uuid = _uuidEnCola;
    if (uuid == null) return;
    // DIN2-1-11: la moneda de ESTA liquidación, no la
    // que el selector tenga al abrir el diálogo.
    final monedaDeLaOp = _monedaEnCola ?? _moneda;
    // F2C-03 (1.48, ALTA): deshacer una liquidación pide
    // confirmación con recibo — importe/moneda del resumen
    // en cola y la consecuencia — con el mismo peso de
    // peligro que liquidar; ya no es un toque suelto entre
    // las acciones seguras.
    final okDeshacer = await DialogoApp.confirmar(
      context,
      titulo: '¿Deshacer esta liquidación?',
      mensaje: 'Se deshace la liquidación en cola en '
          '$monedaDeLaOp${_resumenReciente != null ? ':\n\n$_resumenReciente' : ''}'
          '\n\nEl pendiente del entrenador volverá a '
          'subir y la liquidación dejará de estar en cola.',
      aceptar: 'Deshacer liquidación',
      icono: Icons.undo_rounded,
      peligro: true,
    );
    if (!okDeshacer || !mounted) return;
    setState(() => _deshaciendo = true);
    try {
      await _deshacerEnColaReal(uuid);
    } finally {
      if (mounted) setState(() => _deshaciendo = false);
    }
  }

  Future<void> _deshacerEnColaReal(String uuid) async {
    final ok = await deshacerLiquidacion(uuid);
    if (!mounted) return;
    if (ok) {
      mostrarSnack(context, 'Liquidación deshecha',
          significado: SignificadoChip.exito);
    } else {
      // 20×20 T3 · S06-18: el false del servicio NO
      // siempre es «ya sincronizó» (también: la op ya no
      // está, o la copia de seguridad no se pudo
      // guardar) — no se afirma la causa que no se sabe.
      mostrarSnack(context,
          'Ya no se puede deshacer desde aquí: puede que '
          'ya sincronizó o que la copia de seguridad '
          'falló. Comprueba el estado antes de darla por '
          'sincronizada.',
          significado: SignificadoChip.error);
    }
    await _cargar();
  }

  // (M2-A A1) guarda SÍNCRONA al entrar: antes el setState de
  // _liquidando llegaba DESPUÉS del diálogo de confirmación y
  // un doble toque pasaba dos veces por todo el flujo. La
  // guarda de servicio (crearLiquidacion rechaza la segunda
  // liquidación en cola del mismo entrenador+moneda) es la red
  // final; esta evita el doble diálogo.
  Future<void> _liquidar() async {
    if (_liquidando) return;
    setState(() => _liquidando = true);
    try {
      await _liquidarReal();
    } catch (e) {
      // 1.50 (A5c-13): las lecturas frescas de _liquidarReal
      // (pendienteArqueo / idsPendienteArqueo) precedían al
      // único try que protege crearLiquidacion: un fallo
      // ahí dejaba el botón principal sin respuesta ni
      // rastro. Ahora todo el flujo queda cercado.
      AppLog.error('arqueo', 'liquidar_flujo_fallo', d: '$e');
      _aviso('No se pudo liquidar: ${mensajeErrorAmable(e)}');
    } finally {
      if (mounted) setState(() => _liquidando = false);
    }
  }

  Future<void> _liquidarReal() async {
    final entregado =
        parsearMontoTecleado(_entregadoCtrl.text);
    // Autoauditoría 1.22 #2 (clase N-2 fuera de nómina): NaN no
    // es < 0 ni supera lo esperado (toda comparación con NaN es
    // falsa) y se colaba como monto de liquidación válido.
    if (entregado == null || !entregado.isFinite || entregado < 0) {
      _aviso('Escribe un monto válido.');
      return;
    }
    final esperado = _esperado;
    if (entregado - esperado > 0.01) {
      _aviso('Lo entregado no puede superar lo esperado '
          '(${fmtMonto(esperado)} $_moneda).');
      return;
    }
    if (esperado <= 0) {
      _aviso('No hay pendiente confirmado en $_moneda.');
      return;
    }
    // DIN2-1-03 (1.49): la regla P-GES-19 (entregado 0 con
    // pendiente positivo es imposible) vivía solo en la hoja de
    // mostrador; esta puerta la saltaba y todo el esperado
    // pasaba a arrastre «parcial» sin que entrara un billete,
    // maquillando el faltante real como «aún por entregar».
    final motivoCero =
        motivoEntregadoInvalido(entregado: entregado, esperado: esperado);
    if (motivoCero != null) {
      _aviso(motivoCero);
      return;
    }
    // Autoauditoría 1.22 #2 (D2-04): el «esperado» de la
    // pantalla es una FOTO de _cargar(); los ids se leen frescos
    // aquí. Si entre la carga y la confirmación entró un cobro
    // nuevo (o se anuló uno), validar y confirmar contra la
    // foto liquidaba un monto que ya no era el real y dejaba el
    // resto como arrastre fantasma. Se recalcula y, si cambió,
    // se avisa y se aborta ESTE intento (patrón C1 de
    // panel_resto_caja): Jc confirma de nuevo con la cifra real.
    final fresco = await pendienteArqueo(widget.telegramId);
    final esperadoFresco = _moneda == 'USD' ? fresco.usd : fresco.cup;
    if ((esperadoFresco - esperado).abs() > 0.01) {
      _aviso('El pendiente cambió: era ${fmtMonto(esperado)} '
          '$_moneda y ahora es ${fmtMonto(esperadoFresco)} '
          '$_moneda. La pantalla se actualizó; confirma de nuevo.');
      // 20×20 T5 · S06-15: el aborto NO borra lo tecleado —
      // la recarga conserva el conteo parcial (la bandera
      // que _cargar consume; antes el campo renacía con el
      // esperado completo y el parcial se perdía).
      _preservarConteo = true;
      await _cargar();
      return;
    }
    final opIds =
        await idsPendienteArqueo(widget.telegramId, moneda: _moneda);
    final totalIds = opIds.values.fold<int>(0, (s, l) => s + l.length);
    // 1.15-turnos (#8): el arrastre puro SÍ se puede liquidar: el
    // servidor permite op_ids vacío cuando hay arrastre pendiente.
    // Antes esta guarda atrapaba ese caso (esperado > 0 sin ops
    // nuevas). El servidor sigue siendo el backstop (rechaza el
    // vacío sin arrastre y con esperado > 0.01).
    final parcial = entregado < esperado - 0.01;
    if (!mounted) return;
    // T5 (1.20): la marca de expediente solo tiene sentido
    // con diferencia; el servidor la ignora sin diferencia.
    // 1.29 (Oleada 4, barrido): el diálogo de confirmación
    // vive en un StatefulWidget dueño de su controlador
    // (_DialogoConfirmarLiquidacion); ver su doc.
    final r = await _DialogoConfirmarLiquidacion.mostrar(
      context,
      nombre: widget.nombre,
      esperado: esperado,
      entregado: entregado,
      parcial: parcial,
      moneda: _moneda,
      totalIds: totalIds,
    );
    if (r == null || !mounted) return;
    // DIN2-1-04 (1.49): la reverificación fresca de arriba
    // ocurría ANTES del diálogo; entre el diálogo y el encolado
    // el pendiente podía cambiar (cobro nuevo o anulación) y se
    // liquidaba contra la foto inicial: cierre por importe ya no
    // debido, arrastre fantasma o faltante por la diferencia. La
    // hoja de mostrador reverifica inmediatamente antes de
    // encolar, sin diálogo intermedio; aquí se repite la
    // reverificación DESPUÉS del diálogo, justo antes de crear.
    final fresco2 = await pendienteArqueo(widget.telegramId);
    final esperadoFresco2 = _moneda == 'USD' ? fresco2.usd : fresco2.cup;
    final opIds2 =
        await idsPendienteArqueo(widget.telegramId, moneda: _moneda);
    bool mismosIds(Map<String, List<int>> a, Map<String, List<int>> b) {
      final claves = {...a.keys, ...b.keys};
      for (final k in claves) {
        final la = [...(a[k] ?? const <int>[])]..sort();
        final lb = [...(b[k] ?? const <int>[])]..sort();
        if (la.length != lb.length) return false;
        for (var i = 0; i < la.length; i++) {
          if (la[i] != lb[i]) return false;
        }
      }
      return true;
    }

    if ((esperadoFresco2 - esperado).abs() > 0.01 ||
        !mismosIds(opIds, opIds2)) {
      if (!mounted) return;
      // 20×20 T3 · S01-262: esto decide dinero (hay que
      // confirmar de nuevo con otra cifra) — no va en un
      // aviso que caduca con nombre, dos montos e
      // instrucción dentro: sale en un diálogo que queda
      // hasta que el dueño lo cierra.
      await DialogoApp.confirmar(
        context,
        titulo: 'El pendiente cambió',
        mensaje: 'El pendiente de ${widget.nombre} cambió '
            'mientras confirmabas: era ${fmtMonto(esperado)} '
            '$_moneda y ahora es '
            '${fmtMonto(esperadoFresco2)} $_moneda.\n\n'
            'La pantalla se actualizó; confirma de nuevo '
            'con la cifra nueva.',
        aceptar: 'Entendido',
        cancelar: '',
        icono: Icons.sync_problem_rounded,
      );
      // 20×20 T5 · S06-15: ídem el primer aborto — lo
      // tecleado sobrevive a la recarga del aborto.
      _preservarConteo = true;
      await _cargar();
      return;
    }
    final quiereExpediente = r.abrirExp;
    final explicacionExpediente = r.explicacion;
    // (M2-BC B1) el resumen para el entrenador se compone
    // con la MISMA foto (opIds frescos) antes de encolar.
    final resumen = resumenLiquidacionTexto(
      nombre: widget.nombre,
      fecha: ahoraHabana(),
      moneda: _moneda,
      esperado: esperado,
      entregado: entregado,
      opIds: opIds,
      nota: _notaCtrl.text.trim().isEmpty
          ? null
          : _notaCtrl.text.trim(),
    );
    final messenger = ScaffoldMessenger.of(context);
    try {
      final liqId = await crearLiquidacion(
        entrenadorTelegramId: widget.telegramId,
        entrenadorNombre: widget.nombre,
        montoEsperado: esperado,
        montoEntregado: entregado,
        opIds: opIds,
        moneda: _moneda,
        nota: _notaCtrl.text.trim().isEmpty
            ? null
            : _notaCtrl.text.trim(),
        abrirExpediente: quiereExpediente,
        explicacionExpediente: explicacionExpediente,
      );
      var resumenPersistido = true;
      try {
        await LocalDb.instance.setMeta(
            'resumen_liq_${widget.telegramId}_$_moneda', resumen);
      } catch (e) {
        // 1.50 (A5c-24): sin resumen persistido los botones
        // de WhatsApp/copiar no nacen — el fallo ya no es
        // mudo: queda en bitácora (la liquidación SÍ quedó
        // en cola; lo que se pierde es la comunicación).
        AppLog.error('arqueo', 'resumen_liq_persistir_fallo',
            d: '$e');
        // 20×20 T3 · S06-14: la copia en memoria sostiene
        // las acciones durante esta sesión (ver
        // _refrescarEnCola) y el aviso de éxito lo dice.
        resumenPersistido = false;
        _resumenMemoria = resumen;
        _resumenMemoriaMoneda = _moneda;
      }
      if (mounted) {
        // (M2-BC B2) el aviso de éxito lleva «Deshacer»
        // mientras la op siga en el teléfono.
        mostrarAvisoLiquidacionConDeshacer(
          messenger,
          mensaje: (parcial
                  ? 'Liquidación parcial registrada. Arrastre: '
                      '${fmtMonto(esperado - entregado)} $_moneda.'
                  : 'Liquidación registrada. Se sincronizará en breve.') +
              // 20×20 T3 · S06-14: si el resumen no se
              // pudo guardar, el aviso lo dice — compartir
              // funciona ahora, no tras recargar.
              (resumenPersistido
                  ? ''
                  : ' El resumen no se pudo guardar en el '
                      'teléfono: compártelo ahora si lo '
                      'necesitas.'),
          liqId: liqId,
          alDeshacer: () async {
            if (mounted) await _cargar();
          },
        );
        _notaCtrl.clear();
        await _cargar();
      }
    } catch (e) {
      AppLog.error('arqueo', 'liquidar_fallo', d: '$e');
      _aviso('No se pudo liquidar: ${mensajeErrorAmable(e)}');
    }
  }

  /// 1.36 H-B2 (136-643): formato del importe sembrado en
  /// el campo de entregado (entero sin decimales; con
  /// decimales, dos) — el mismo criterio del cambio de
  /// moneda.
  // 1.49 (A5c-07): el formato compartido de caja_reglas.
  String _fmtEntregado(double v) => fmtMontoTecleado(v);

  void _aviso(String msg) {
    if (!mounted) return;
    mostrarSnack(context, msg);
  }


  /// F3B-17 (1.48): cabecera de un día del historial —
  /// fecha legible, conteo y total entregado por moneda;
  /// tocarla pliega/despliega las liquidaciones del día.
  Widget _cabeceraDiaHistorial(GrupoHistorialDia g) {
    final colapsado = _diasColapsados.contains(g.dia);
    final totales = [
      if (g.entregadoCup > 0) '${fmtMonto(g.entregadoCup)} CUP',
      if (g.entregadoUsd > 0) '${fmtMonto(g.entregadoUsd)} USD',
    ].join(' + ');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadio.md),
        onTap: () => setState(() {
          if (colapsado) {
            _diasColapsados.remove(g.dia);
          } else {
            _diasColapsados.add(g.dia);
          }
        }),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppEspacio.xs),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${fmtFecha(g.dia)} · ${g.filas.length} '
                  'liquidaci${g.filas.length == 1 ? 'ón' : 'ones'}'
                  '${totales.isEmpty ? '' : ' · $totales'}',
                  style: AppTexto.secundario
                      .copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              Icon(colapsado
                  ? Icons.expand_more_rounded
                  : Icons.expand_less_rounded),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // DIN2-1-18 (1.49): el Detalle comprueba por sí
    // mismo que quien liquida es el dueño (antes la
    // defensa era solo el emplazamiento; el motor ya
    // exigía isOwner + CAMPO-15 en el servicio).
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Arqueo · ${widget.nombre}'),
        body: const Center(
            child: Text('Solo el dueño puede ver este arqueo.')),
      );
    }
    // 1.50 (A5c-16): durante crearLiquidacion el Detalle
    // no se cierra — perder el resultado/aviso invita a
    // repetir la liquidación (patrón DIN-A-07 de la hoja
    // de arqueo, extendido a esta superficie).
    return PopScope(
      // 20×20 T5 · S06-17: el deshacer en vuelo también
      // retiene la pantalla — antes PopScope solo miraba
      // _liquidando y salir a mitad de un deshacer dejaba
      // su resultado sin enseñar (invita a repetirlo).
      canPop: !_liquidando && !_deshaciendo,
      child: Scaffold(
      appBar: appBarIron( 'Arqueo · ${widget.nombre}'),
      body: Column(
        children: [
          // SL-5 G07-2: sin SyncBanner propio en el detalle
          // (uso retirado; la sync se dice una vez en la
          // cáscara — ver la nota en ArqueoScreen / GC-2).
          Expanded(
            child: _falloCarga && !_cargando
                // SL-5 G07-1: el detalle fallido se pinta
                // como error con Reintentar, no como un
                // pendiente de 0 con historial vacío.
                ? EstadoError(
                    titulo: 'No se pudo leer este arqueo',
                    detalle: 'El pendiente y el historial no '
                        'se pudieron leer. Reintenta.',
                    onReintentar: _cargar,
                  )
                : _cargando
                // (M2-BC C5) esqueleto estructural en vez del
                // spinner genérico.
                ? ListView(
                    padding: const EdgeInsets.all(AppEspacio.lg),
                    children: const [SkeletonLista(items: 3)],
                  )
                : ListView(
                    padding: const EdgeInsets.all(AppEspacio.lg),
                    children: [
                      // Selector de moneda (si hay USD o
                      // una liquidación USD en cola: S06-12).
                      if (_usd > 0 || _hayColaUsd)
                        Padding(
                          padding:
                              const EdgeInsets.only(bottom: AppEspacio.sm),
                          child: SegmentedButton<String>(
                            // 1.36 H-B2 (136-643): sin check.
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(
                                  value: 'CUP', label: Text('CUP')),
                              ButtonSegment(
                                  value: 'USD', label: Text('USD')),
                            ],
                            selected: {_moneda},
                            onSelectionChanged: (s) {
                              setState(() {
                                // A5c-23: lo tecleado de la
                                // moneda saliente se guarda
                                // antes de cambiar.
                                _tecleadoPorMoneda[_moneda] =
                                    _entregadoCtrl.text;
                                _moneda = s.first;
                                // DIN2-1-11: el sello y el
                                // resumen de la moneda
                                // anterior se limpian YA, no
                                // cuando aterrice el refresco.
                                _uuidEnCola = null;
                                _resumenReciente = null;
                                _monedaEnCola = null;
                                _entregadoCtrl.text =
                                    _tecleadoPorMoneda[_moneda] ??
                                        (_esperado > 0
                                            ? _fmtEntregado(_esperado)
                                            : '');
                              });
                              unawaited(_refrescarEnCola());
                            },
                          ),
                        ),
                      Tarjeta(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                // 1.40 (ADJ-SISG-06): el título
                                // cede y se pliega antes de
                                // empujar el sello fuera de la
                                // tarjeta (con Barlow la fila
                                // desbordaba a 360 dp).
                                const Expanded(
                                  child: Text('Pendiente confirmado',
                                      style: AppTexto.subtitulo),
                                ),
                                if (_uuidEnCola != null)
                                  // (M2-BC C4) sello con
                                  // micro-animación mientras la
                                  // liquidación de esta moneda sigue
                                  // en cola en este teléfono.
                                  // 1.37 (137-12, ADJ-09 A2R1-D1):
                                  // el sello decía «LIQUIDADO» en
                                  // verde — un hecho final — cuando
                                  // el servidor aún no confirma
                                  // nada; dice «EN COLA» en ámbar
                                  // (pendiente), y «LIQUIDADO»
                                  // queda para lo confirmado.
                                  // 1.41 (pieza 9b): el sello pasa
                                  // a ser el MOLDE de la casa
                                  // (SelloVeredicto) — este fue su
                                  // original hecho a mano.
                                  const SelloVeredicto(
                                    texto: 'EN COLA',
                                    significado:
                                        SignificadoSello.pendiente,
                                    animado: true,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            // 136-643: el pendiente cuenta
                            // hasta su valor.
                            MontoAnimado(
                              valor: _esperado,
                              formato: (v) =>
                                  '${fmtMonto(v)} $_moneda',
                              style: AppTexto.displayPequeno.copyWith(
                                  color: AppColores.naranja),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Calculado solo sobre datos confirmados por '
                              'el servidor (sin operaciones en cola).',
                              style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(
                                      context)),
                            ),
                            // 1.25 T05: el puente con la cifra de
                            // Hub/Mi Turno/Detalle cuando difiere:
                            // la diferencia es lo sin sincronizar,
                            // no un error de cuentas.
                            if ((_totalMoneda - _esperado).abs() > 0.01) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Pendiente total: '
                                '${fmtMonto(_totalMoneda)} $_moneda. '
                                'La diferencia con el confirmado es '
                                'dinero aún sin sincronizar: se podrá '
                                'liquidar cuando suba al servidor.',
                                style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(
                                        context)),
                              ),
                            ],
                            // 1.39 (Argón M3B-03): lo ya
                            // recogido en mano que aún no se
                            // aplica a ningún pago, con su
                            // moneda — en el detalle tampoco
                            // se veía en ninguna parte.
                            if (_falloSinAplicar) ...[
                              const SizedBox(height: 4),
                              Text(
                                'El recogido sin aplicar no se '
                                'pudo leer: la cifra puede estar '
                                'incompleta. Reintenta antes de '
                                'liquidar.',
                                style: AppTexto.metadato.copyWith(
                                    color: AppColores.alerta),
                              ),
                            ],
                            if (_sinAplicarCup > 0.01 ||
                                _sinAplicarUsd > 0.01) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Recogido sin aplicar: '
                                '${[
                                  if (_sinAplicarCup > 0.01)
                                    '${fmtMonto(_sinAplicarCup)} CUP',
                                  if (_sinAplicarUsd > 0.01)
                                    '${fmtMonto(_sinAplicarUsd)} USD',
                                ].join(' + ')}. '
                                'Ya está en tu mano: se descuenta '
                                'cuando sincronice sus pagos.',
                                style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(
                                        context)),
                              ),
                            ],
                          ],
                        ),
                      ),
                      // 20×20 T3 · S06-13: si la
                      // comprobación de la cola falló, se
                      // dice — la ausencia del panel de
                      // abajo no afirma «sin liquidación
                      // en cola».
                      if (_enColaSinComprobar) ...[
                        const SizedBox(height: AppEspacio.md),
                        const Text(
                          'La liquidación en cola no se '
                          'pudo comprobar en esta carga.',
                          style: AppTexto.secundario,
                        ),
                      ],
                      // (M2-BC B1/B2) panel de la liquidación
                      // EN COLA de esta moneda: enviar el
                      // resumen al entrenador o deshacerla
                      // mientras no haya sincronizado.
                      if (_uuidEnCola != null) ...[
                        const SizedBox(height: AppEspacio.md),
                        Tarjeta(
                          child: Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Liquidación en cola de '
                                'sincronización',
                                style: AppTexto.cuerpo.copyWith(
                                    fontWeight: FontWeight.w600),
                              ),
                              Text(
                                'Aún está en este teléfono: puedes '
                                'enviar el resumen o deshacerla. '
                                'Cuando sincronice, el pendiente '
                                'bajará y ya no se podrá deshacer '
                                'desde aquí.',
                                style: AppTexto.metadato.copyWith(
                                    color: AppColores.textoSecundario(
                                        context)),
                              ),
                              const SizedBox(height: AppEspacio.sm),
                              Wrap(
                                spacing: AppEspacio.sm,
                                children: [
                                  if (_resumenReciente != null)
                                    OutlinedButton.icon(
                                      icon: const Icon(
                                          Icons.chat_rounded,
                                          size: 18),
                                      label: const Text(
                                          'Resumen por WhatsApp'),
                                      onPressed: _enviarResumen,
                                    ),
                                  if (_resumenReciente != null)
                                    TextButton.icon(
                                      icon: const Icon(
                                          Icons.copy_rounded,
                                          size: 18),
                                      label:
                                          const Text('Copiar resumen'),
                                      onPressed: _copiarResumen,
                                    ),
                                  TextButton.icon(
                                    icon: const Icon(
                                        Icons.undo_rounded,
                                        size: 18),
                                    label: const Text(
                                        'Deshacer liquidación'),
                                    onPressed: _deshaciendo
                                        ? null
                                        : _deshacerEnCola,
                                    style: TextButton.styleFrom(
                                        foregroundColor:
                                            AppColores.error),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: AppEspacio.md),
                      const Text('Nueva liquidación', style: AppTexto.subtitulo),
                      // 20×20 T5 · S06-20: con una liquidación
                      // de ESTA moneda ya en cola, el formulario
                      // lo DICE: otra de la misma moneda la
                      // rechaza la guarda del servicio hasta
                      // que la primera sincronice (la de la
                      // otra moneda sigue su curso cambiando
                      // la moneda arriba).
                      if (_uuidEnCola != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Ya hay una liquidación en $_moneda '
                          'esperando sincronizar: otra de la '
                          'misma moneda será rechazada hasta '
                          'que suba.',
                          style: AppTexto.metadato.copyWith(
                              color: AppColores.alerta),
                        ),
                      ],
                      const SizedBox(height: AppEspacio.sm),
                      // 1.32 (O2F2, Pieza 4): lo entregado se
                      // teclea con el pad del mostrador; el
                      // parseo de _liquidar lee el controlador
                      // igual que antes. El campo viene
                      // precargado con lo esperado (la foto de
                      // la pantalla): el pad lo confirma o lo
                      // corrige dígito a dígito.
                      CampoMontoPad(
                        etiqueta: 'Monto entregado ($_moneda)',
                        valor: _entregadoCtrl.text,
                        sufijo: _moneda,
                        onTap: () async {
                          final v = await mostrarHojaMontoPad(
                            context,
                            titulo: 'Monto entregado ($_moneda)',
                            valorInicial: _entregadoCtrl.text,
                            sufijo: _moneda,
                          );
                          if (v == null || !mounted) return;
                          _entregadoCtrl.text = v;
                          setState(() {});
                        },
                      ),
                      // 1.36 H-B2 (136-643): atajos del
                      // importe entregado.
                      if (_esperado > 0)
                        Wrap(
                          spacing: AppEspacio.sm,
                          children: [
                            ActionChip(
                              label: const Text('Todo'),
                              onPressed: () => setState(() =>
                                  _entregadoCtrl.text =
                                      _fmtEntregado(_esperado)),
                            ),
                            ActionChip(
                              label: const Text('Mitad'),
                              onPressed: () => setState(() =>
                                  _entregadoCtrl.text = _fmtEntregado(
                                      _esperado / 2)),
                            ),
                          ],
                        ),
                      const SizedBox(height: AppEspacio.sm),
                      // 136-643: la nota con el campo de la
                      // casa, no un TextField crudo.
                      // S06-22: plegada hasta que se pide.
                      if (_notaAbierta)
                        CampoTexto(
                          controller: _notaCtrl,
                          etiqueta: 'Nota (opcional)',
                        )
                      else
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            icon: const Icon(Icons.note_add_rounded,
                                size: 18),
                            label: const Text('Añadir nota'),
                            onPressed: () =>
                                setState(() => _notaAbierta = true),
                          ),
                        ),
                      const SizedBox(height: AppEspacio.md),
                      BotonPrimario(
                        texto: 'Liquidar',
                        icono: Icons.point_of_sale_rounded,
                        cargando: _liquidando,
                        // 20×20 T5 · S06-19: con el recogido
                        // sin aplicar SIN LEER (_falloSinAplicar),
                        // la cifra puede estar incompleta y la
                        // alerta de arriba manda: Liquidar se
                        // bloquea hasta releer, no solo se avisa
                        // en metadato.
                        onPressed: (_liquidando || _falloSinAplicar)
                            ? null
                            : _liquidar,
                      ),
                      const SizedBox(height: AppEspacio.lg),
                      const Text('Historial', style: AppTexto.subtitulo),
                      if (_falloExpedientes)
                        const Text(
                          'Los expedientes no se pudieron leer: '
                          'se enseña la última foto conocida.',
                          style: AppTexto.secundario,
                        ),
                      const SizedBox(height: AppEspacio.sm),
                      // 1.25 T118 (F2-21): resumen del mes
                      // sobre la lista plana (antes había que
                      // sumar las tarjetas a ojo). Solo CUP en
                      // las cifras: las monedas no se mezclan.
                      if (_historial.isNotEmpty)
                        Builder(builder: (ctx) {
                          final prefMes = hoyHabanaIso().substring(0, 7);
                          // 1.37 (137-07, ADJ-22 F24): el mes
                          // de cada liquidación es su mes
                          // habanero, no el prefijo UTC crudo
                          // de `creada_en`.
                          final delMes = _historial
                              .where((h) =>
                                  mesNegocioHabana(h['creada_en']) ==
                                  prefMes)
                              .toList();
                          if (delMes.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          final entregadoCup = delMes
                              .where((h) =>
                                  (h['moneda'] ?? 'CUP') == 'CUP')
                              .fold<double>(
                                  0,
                                  (a, h) =>
                                      a +
                                      ((h['monto_entregado'] as num?)
                                              ?.toDouble() ??
                                          0));
                          final entregadoUsd = delMes
                              .where((h) =>
                                  (h['moneda'] ?? 'CUP') == 'USD')
                              .fold<double>(
                                  0,
                                  (a, h) =>
                                      a +
                                      ((h['monto_entregado'] as num?)
                                              ?.toDouble() ??
                                          0));
                          final diferenciasCup = delMes
                              .where((h) =>
                                  (h['moneda'] ?? 'CUP') == 'CUP')
                              .fold<double>(
                                  0,
                                  (a, h) =>
                                      a + (diferenciaDeLiquidacion(h) ?? 0));
                          // 1.39 (Argón M3B-07): las
                          // diferencias USD también se suman
                          // (antes el resumen las ignoraba) y
                          // la cláusula solo se pinta cuando
                          // hay diferencia en alguna moneda
                          // (filas en cero no aparecen).
                          final diferenciasUsd = delMes
                              .where((h) =>
                                  (h['moneda'] ?? 'CUP') == 'USD')
                              .fold<double>(
                                  0,
                                  (a, h) =>
                                      a + (diferenciaDeLiquidacion(h) ?? 0));
                          final hayDiferencias =
                              diferenciasCup > 0.01 ||
                                  diferenciasUsd > 0.01;
                          // 1.36 H-B2 (136-644): el resumen
                          // del mes en su propia tarjeta.
                          return Padding(
                            padding: const EdgeInsets.only(
                                bottom: AppEspacio.sm),
                            child: Tarjeta(
                              child: Text(
                                'Este mes: ${delMes.length} '
                                'liquidaci${delMes.length == 1 ? 'ón' : 'ones'} · '
                                '${[
                                    if (entregadoCup > 0)
                                      '${fmtMonto(entregadoCup)} CUP entregados',
                                    if (entregadoUsd > 0)
                                      '${fmtMonto(entregadoUsd)} USD entregados',
                                  ].join(' + ')}'
                                '${hayDiferencias ? ' · diferencias: ${[
                                    if (diferenciasCup > 0.01)
                                      '${fmtMonto(diferenciasCup)} CUP',
                                    if (diferenciasUsd > 0.01)
                                      '${fmtMonto(diferenciasUsd)} USD',
                                  ].join(' + ')}' : ''}',
                                style: AppTexto.secundario,
                              ),
                            ),
                          );
                        }),
                      if (_historial.isEmpty)
                        // 1.35 (UI-10): vacío de la casa en
                        // su forma de sección (sin marco).
                        const EstadoVacio(
                          sinMarco: true,
                          icono: Icons.handshake_rounded,
                          titulo: 'Sin liquidaciones registradas',
                          subtitulo:
                              'Cuando liquides un arqueo, quedará '
                              'en este historial.',
                        ),
                      for (final g in _gruposHistorial) ...[
                        _cabeceraDiaHistorial(g),
                        if (!_diasColapsados.contains(g.dia))
                          for (final h in g.filas)
                        Padding(
                          padding: const EdgeInsets.only(
                              bottom: AppEspacio.sm),
                          // 136-644: la fila se anuncia con
                          // su resumen completo.
                          child: Semantics(
                            label: '${h['estado'] == 'parcial' ? 'Parcial' : 'Liquidado'}: '
                                '${fmtMonto(h['monto_entregado'])} ${h['moneda'] ?? 'CUP'}, '
                                'esperado ${fmtMonto(h['monto_esperado'])}',
                            child: Tarjeta(
                            child: Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      '${fmtMonto(h['monto_entregado'])} '
                                      '${h['moneda'] ?? 'CUP'}',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w700),
                                    ),
                                    // SL-5 G07-8: chip de estado
                                    // de la casa (ChipEstado), no
                                    // un Container armado a mano.
                                    // 1.36 H-B2 (136-644): el chip
                                    // cruza al cambiar de estado.
                                    AnimatedSwitcher(
                                      duration: AppMovimiento.corta,
                                      child: ChipEstado.semantico(
                                        key: ValueKey(
                                            '${h['estado']}'),
                                        texto:
                                            h['estado'] == 'parcial'
                                                ? 'Parcial'
                                                : 'Liquidado',
                                        significado:
                                            h['estado'] == 'parcial'
                                                ? SignificadoChip.alerta
                                                : SignificadoChip.exito,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  // 1.39 (Argón M3B-09): el
                                  // esperado y el arrastre
                                  // llevan SU moneda (una
                                  // liquidación USD enseñaba
                                  // las cifras sin moneda y se
                                  // leían como CUP).
                                  'Esperado: ${fmtMonto(h['monto_esperado'])} ${h['moneda'] ?? 'CUP'}'
                                  '${(h['saldo_arrastre'] as num? ?? 0) > 0 ? ' · Arrastre: ${fmtMonto(h['saldo_arrastre'])} ${h['moneda'] ?? 'CUP'}' : ''}',
                                  style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(
                                          context)),
                                ),
                                Text(
                                  // SL-5 G07-5: fecha habanera
                                  // con fmtFecha y autor legible
                                  // (nombre; «—» si no viene),
                                  // nunca el ISO ni el id crudos.
                                  '${fmtFecha('${h['creada_en'] ?? ''}')} · por '
                                  '${'${h['creada_por'] ?? ''}'.trim().isEmpty ? '—' : '${h['creada_por']}'.trim()}',
                                  style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(
                                          context)),
                                ),
                                if ((h['nota'] as String?)?.isNotEmpty ==
                                    true)
                                  Text('${h['nota']}',
                                      style:
                                          AppTexto.metadato),
                                // 1.36 H-B2 (136-644): repetir
                                // esta liquidación siembra su
                                // importe (y su moneda) en el
                                // formulario de arriba.
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton.icon(
                                    icon: const Icon(
                                        Icons.replay_rounded,
                                        size: 18),
                                    label: const Text('Repetir'),
                                    onPressed: () {
                                      final monedaH =
                                          '${h['moneda'] ?? 'CUP'}';
                                      // 1.39 (Argón M3B-07): no
                                      // cambiar a USD sin
                                      // pendiente USD — el
                                      // selector de moneda solo
                                      // se pinta con _usd > 0 y
                                      // la pantalla quedaba en
                                      // una moneda sin selector
                                      // ni salida.
                                      if (monedaH == 'USD' &&
                                          _usd <= 0) {
                                        mostrarSnack(context,
                                            'Esa liquidación fue en '
                                            'USD y ya no hay '
                                            'pendiente en USD: no '
                                            'se cargó.',
                                            significado:
                                                SignificadoChip.alerta);
                                        return;
                                      }
                                      setState(() {
                                        if (monedaH != _moneda) {
                                          _moneda = monedaH;
                                        }
                                        _entregadoCtrl.text =
                                            _fmtEntregado(
                                                (h['monto_entregado']
                                                            as num?)
                                                        ?.toDouble() ??
                                                    0);
                                      });
                                      // 1.39 (Argón M3B-07): al
                                      // cambiar de moneda por
                                      // esta vía, el sello «EN
                                      // COLA» se re-verifica
                                      // (como en el selector).
                                      unawaited(_refrescarEnCola());
                                      mostrarSnack(context,
                                          'Importe cargado en el '
                                          'formulario de liquidación',
                                          significado:
                                              SignificadoChip.exito);
                                    },
                                  ),
                                ),
                                // T5 (1.20): el expediente de
                                // esta liquidación, o el botón
                                // para abrirlo si faltó dinero.
                                if (_expedientes['${h['id']}'] !=
                                    null) ...[
                                  const SizedBox(
                                      height: AppEspacio.sm),
                                  chipExpedienteDiferencia(
                                      _expedientes['${h['id']}']!),
                                ] else if (diferenciaDeLiquidacion(h) ==
                                    null) ...[
                                  // 1.50 A5a-29: liquidación
                                  // incompleta: «Sin dato» y SIN
                                  // «Abrir expediente» sobre una
                                  // cifra que no existe.
                                  const SizedBox(
                                      height: AppEspacio.sm),
                                  Text('Sin dato: liquidación incompleta',
                                      style: AppTexto.metadato),
                                ] else if ((diferenciaDeLiquidacion(h) ??
                                        0) >
                                    0.01)
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton.icon(
                                      icon: const Icon(
                                          Icons.folder_open_rounded,
                                          size: 18),
                                      label: const Text(
                                          'Abrir expediente'),
                                      // Yunque R4-M7-1: guarda
                                      // de vuelo + error
                                      // visible (la guarda del
                                      // servicio lanza si ya
                                      // hay expediente o
                                      // apertura en curso).
                                      onPressed: _abriendoExpediente
                                              .contains(
                                                  '${h['id']}')
                                          ? null
                                          : () async {
                                              final liqId =
                                                  '${h['id']}';
                                              setState(() =>
                                                  _abriendoExpediente
                                                      .add(liqId));
                                              try {
                                                await DiferenciasCajaService
                                                    .instance
                                                    .abrir(
                                                        liquidacionId:
                                                            liqId);
                                                if (!context
                                                    .mounted) {
                                                  return;
                                                }
                                                mostrarSnack(context,
                                                    'Expediente abierto '
                                                    '(se sincronizará)',
                                                    significado:
                                                        SignificadoChip
                                                            .exito);
                                                _cargar();
                                              } catch (e) {
                                                if (!context
                                                    .mounted) {
                                                  return;
                                                }
                                                mostrarSnack(context,
                                                    mensajeErrorAmable(e),
                                                    significado:
                                                        SignificadoChip
                                                            .error);
                                              } finally {
                                                if (mounted) {
                                                  setState(() =>
                                                      _abriendoExpediente
                                                          .remove(
                                                              liqId));
                                                }
                                              }
                                            },
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
      ),
    );
  }
}

/// 1.29 (Oleada 4, barrido de diálogos): «Confirmar
/// liquidación» del arqueo como StatefulWidget DUEÑO de su
/// controlador (el de la explicación del expediente),
/// dispuesto en dispose() — el patrón de la casa. Antes el
/// controlador se creaba en el método y se disponía nada
/// más resolver el showDialog, con la animación de salida
/// aún reconstruyendo el campo (defecto D-B1-08). El cuerpo
/// del diálogo (recibo, barra y marca de expediente) se
/// movió verbatim; devuelve si se abre expediente y la
/// explicación tecleada.
class _DialogoConfirmarLiquidacion extends StatefulWidget {
  const _DialogoConfirmarLiquidacion({
    required this.nombre,
    required this.esperado,
    required this.entregado,
    required this.parcial,
    required this.moneda,
    required this.totalIds,
  });

  final String nombre;
  final double esperado;
  final double entregado;
  final bool parcial;
  final String moneda;
  final int totalIds;

  /// 1.32 (O2F2, Pieza 4): la confirmación de la
  /// liquidación se muestra como HOJA (mostrar) y se
  /// confirma DESLIZANDO — la primitiva no puede vivir
  /// dentro de un AlertDialog (su LayoutBuilder no
  /// responde las dimensiones intrínsecas que el diálogo
  /// pide al medirse). El recibo y sus reglas no cambian.
  static Future<({bool abrirExp, String explicacion})?> mostrar(
    BuildContext context, {
    required String nombre,
    required double esperado,
    required double entregado,
    required bool parcial,
    required String moneda,
    required int totalIds,
  }) {
    return showModalBottomSheet<({bool abrirExp, String explicacion})>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _DialogoConfirmarLiquidacion(
        nombre: nombre,
        esperado: esperado,
        entregado: entregado,
        parcial: parcial,
        moneda: moneda,
        totalIds: totalIds,
      ),
    );
  }

  @override
  State<_DialogoConfirmarLiquidacion> createState() =>
      _DialogoConfirmarLiquidacionState();
}

class _DialogoConfirmarLiquidacionState
    extends State<_DialogoConfirmarLiquidacion> {
  final _expCtrl = TextEditingController();
  bool _abrirExp = false;

  @override
  void dispose() {
    _expCtrl.dispose();
    super.dispose();
  }

  /// (M2-BC C4) fila del recibo: la misma de la pantalla.
  /// 1.49 (A5c-09): delega en la fila compartida
  /// [FilaReciboHojaDinero] (que ya expone destacado, color
  /// y el relleno de 3 de este diálogo): misma anatomía,
  /// una sola implementación.
  Widget _filaRecibo(String etiqueta, String valor,
      {bool destacado = false, Color? color}) {
    return FilaReciboHojaDinero(
      etiqueta: etiqueta,
      valor: valor,
      manda: true,
      destacado: destacado,
      color: color,
      rellenoVertical: 3,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
        padding: EdgeInsets.only(
          left: AppEspacio.lg,
          right: AppEspacio.lg,
          top: AppEspacio.sm,
          bottom: MediaQuery.of(context).viewInsets.bottom +
              AppEspacio.lg,
        ),
        child: SingleChildScrollView(
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.receipt_long_rounded,
                    color: AppColores.naranja),
                SizedBox(width: AppEspacio.sm),
                // 1.40 (ADJ-SISG-06): el título del diálogo
                // se pliega antes de desbordar la hoja
                // (con Barlow desbordaba 27 px a 360 dp).
                Expanded(
                  child: Text('Confirmar liquidación',
                      style: AppTexto.titulo),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.md),
            // (M2-BC C4) el diálogo como RECIBO: filas
            // claras widget.esperado / widget.entregado / diferencia o
            // arrastre dentro de una tarjeta con borde, en
            // vez de textos sueltos.
            Container(
              padding: const EdgeInsets.all(AppEspacio.md),
              decoration: BoxDecoration(
                color: AppColores.superficie(context),
                border: Border.all(color: AppColores.bordeTarjeta(context)),
                borderRadius: BorderRadius.circular(AppRadio.md),
              ),
              child: Column(
                children: [
                  _filaRecibo('Entrenador', widget.nombre),
                  _filaRecibo('Esperado',
                      '${fmtMonto(widget.esperado)} ${widget.moneda}'),
                  _filaRecibo(
                    'Entregado',
                    '${fmtMonto(widget.entregado)} ${widget.moneda}',
                    destacado: true,
                  ),
                  const Divider(height: 16),
                  _filaRecibo(
                    widget.parcial ? 'Queda de arrastre' : 'Diferencia',
                    widget.parcial
                        ? '${fmtMonto(widget.esperado - widget.entregado)} ${widget.moneda}'
                        : 'Sin diferencia',
                    // F2C-15 (1.48): el estado parcial se
                    // señaliza UNA vez y con UN color — el
                    // ámbar de la barra, no rojo aquí y
                    // ámbar allí.
                    color: widget.parcial
                        ? AppColores.alerta
                        : AppColores.exito,
                  ),
                ],
              ),
            ),
            // C3 (estéticas 1.19): comparación visual — barra
            // de cuánto se entregó y diferencia destacada
            // (verde si cuadra, rojo si falta; lo parcial
            // queda como arrastre).
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadio.circular),
              child: LinearProgressIndicator(
                value: widget.esperado > 0
                    ? (widget.entregado / widget.esperado).clamp(0.0, 1.0)
                    : 0,
                minHeight: 8,
                // F2C-15 (1.48): el rastro de la barra se
                // ve (antes un borde al 30 % era casi
                // invisible).
                backgroundColor: AppColores.borde(context),
                valueColor: AlwaysStoppedAnimation<Color>(
                    widget.parcial ? AppColores.alerta : AppColores.exito),
              ),
            ),
            // F2C-15 (1.48): la diferencia se dice UNA
            // vez — en la fila del recibo de arriba, con el
            // formato monetario de la tarjeta; el texto
            // redundante bajo la barra desaparece.
            const SizedBox(height: 8),
            Text(
                widget.totalIds == 1
                    ? '1 operación incluida.'
                    : '${widget.totalIds} operaciones incluidas.',
                style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context))),
            // T5 (1.20): abrir el expediente AQUÍ, en la
            // misma op, solo si la diferencia no es el
            // arrastre normal.
            if (widget.parcial) ...[
              const SizedBox(height: AppEspacio.sm),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _abrirExp,
                onChanged: (v) =>
                    setState(() => _abrirExp = v ?? false),
                title: const Text(
                    'Abrir expediente por esta diferencia',
                    style: AppTexto.cuerpo),
                // 20×20 T2 · S06-30: la explicación de dos
                // líneas solo se despliega AL MARCARLO (el
                // checkbox es la decisión ocasional del
                // arqueo parcial; su glosa permanente
                // empujaba el deslizador de confirmar).
                subtitle: _abrirExp
                    ? const Text(
                        // F2C-15 (1.48): la condición va en
                        // positivo: para diferencias que no son
                        // el arrastre normal.
                        'Para una diferencia que no es el '
                        'arrastre normal: queda registrada con '
                        'causa y resolución.',
                        style: AppTexto.metadato)
                    : null,
              ),
              if (_abrirExp)
                TextField(
                  controller: _expCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Explicación (opcional)',
                    border: OutlineInputBorder(),
                  ),
                  maxLines: 2,
                ),
            ],
            const SizedBox(height: AppEspacio.lg),
            DeslizarConfirmar(
              texto: 'Desliza para liquidar',
              textoConfirmando: 'Liquidando…',
              habilitado: true,
              soloConsentimiento: true,
              onConfirmar: () => Navigator.of(context).pop((
                abrirExp: _abrirExp,
                explicacion: _expCtrl.text,
              )),
            ),
            const SizedBox(height: AppEspacio.sm),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancelar'),
              ),
            ),
          ],
          ),
        ),
    );
  }
}
