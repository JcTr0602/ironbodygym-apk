/// Centro de Compras y Extracto (E4, Bloque 2 NÚCLEO, 1.10.0,
/// EXTENDIDO en 1.13.0, Bloque 4: la vista de ventas SE LLAMA
/// Extracto y muestra el nombre visible del producto en cada fila
/// de servicio, sin duplicar el E4).
/// Argón AMARILLO ajuste 5).
///
/// «Un solo sitio» = esta pantalla dentro del Panel. La pantalla
/// operativa de Ventas diarias NO se toca: el turno sigue
/// despachando desde allí.
///
/// El Extracto unifica en LECTURA tres fuentes (sin duplicar nada):
/// - ventas_suplementos (ventas del turno),
/// - servicio_ventas (dosis y servicios del turno),
/// - compras manuales (tabla local `compras`: solo para compras
///   fuera del turno que el dueño registra desde aquí; las ventas
///   del turno ya aparecen solas y NO se vuelven a registrar).
///
/// Filtros: Todo | Suplementos | Servicios. La cabecera muestra
/// SIEMPRE Total General + Subtotal Suplementos + Subtotal Servicios
/// (sobre todas las filas no anuladas, no solo sobre el filtro).
///
/// Correcciones: una compra manual se anula desde aquí con motivo
/// (op anular_compra). Una venta del turno NO se corrige desde aquí:
/// su detalle lo dice y remite a su pantalla (decisión mínima para
/// no duplicar los flujos de reverso que ya existen).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../auth.dart';
import '../errores_sync.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../precio_cobro.dart';
import '../servicios.dart';
import '../sync.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'primitivas.dart';
import 'historial_ventas.dart';
import 'servicios_historial.dart';
import '../app_log.dart';
import 'foto_resuelta.dart';

/// 1.25 T93, PURO: ¿la fecha cae en el período elegido
/// del Extracto? 'hoy' | 'semana' (desde el lunes) |
/// 'mes' | 'todo'. Fechas ISO comparables como texto;
/// la semana se calcula con aritmética de fecha pura
/// (sumarDiasIso), nunca con Duration sobre el reloj.
bool filaEnPeriodoExtracto(
    String fechaIso, String periodo, String hoyIso) {
  if (periodo == 'todo') return true;
  final f = fechaIso.length >= 10 ? fechaIso.substring(0, 10) : fechaIso;
  if (f.isEmpty) return false;
  final hoy = DateTime.tryParse(hoyIso);
  switch (periodo) {
    case 'hoy':
      return f == hoyIso;
    case 'semana':
      if (hoy == null) return false;
      final lunes = sumarDiasIso(hoyIso, -(hoy.weekday - 1));
      return f.compareTo(lunes) >= 0 && f.compareTo(hoyIso) <= 0;
    case 'mes':
      // 20×20 T2 · m045-03: el mes tampoco admite fechas
      // futuras (la semana ya cerraba en hoy): una compra
      // fechada mañana no entra en el total de este mes.
      return hoyIso.length >= 7 &&
          f.length >= 7 &&
          f.substring(0, 7) == hoyIso.substring(0, 7) &&
          f.compareTo(hoyIso) <= 0;
    default:
      // 20×20 T2 · m045-02: un período desconocido no
      // mezcla todo el histórico: no casa con nada.
      return false;
  }
}

/// Destino de «Ir a la venta» desde el Extracto (PURO): la venta del
/// turno se abre en su pantalla (suplementos → Historial de ventas,
/// servicios → Historial de servicios) con su id para resaltarla.
/// Las compras manuales no tienen pantalla de venta: null.
({String pantalla, int id})? destinoVentaExtracto(
    Map<String, dynamic> f) {
  final detalle = f['detalle'];
  if (detalle is! Map<String, dynamic>) return null;
  final id = (detalle['id'] as num?)?.toInt();
  if (id == null) return null;
  switch (f['origen']) {
    case 'suplemento':
      return (pantalla: 'historial_ventas', id: id);
    case 'servicio':
      return (pantalla: 'historial_servicios', id: id);
    default:
      return null;
  }
}

/// Yunque Exhaustivo D-01 (PURO): los telegram ids implicados
/// en las ventas de servicio que el Historial de Servicios va
/// a mostrar: el vendedor de cada venta (vendedor_id, con
/// respaldo en registrado_por) y el titular de cada pomo.
/// SOLO esos ids se resuelven por la vía indexada
/// (LocalDb.nombresPorTelegramIds); antes _irAVenta barría
/// TODO el espejo de pagos para armar el mapa de personas.
Set<int> tidsImplicadosServicios(
    List<Map<String, dynamic>> ventas,
    List<Map<String, dynamic>> pomos) {
  final tids = <int>{};
  for (final v in ventas) {
    final tid = LocalDb.normalizarTelegramId(v['vendedor_id']) ??
        LocalDb.normalizarTelegramId(v['registrado_por']);
    if (tid != null) tids.add(tid);
  }
  for (final p in pomos) {
    final tid = LocalDb.normalizarTelegramId(p['titular_telegram_id']);
    if (tid != null) tids.add(tid);
  }
  return tids;
}

/// Yunque Exhaustivo D-01 (PURO): el nombre que la PROPIA
/// venta de servicio trae (registrado_por_nombre), por
/// vendedor. Es la vía que resuelve al vendedor SIN pagos
/// registrados: la resolución por ids lo busca en `pagos` y
/// ese vendedor no aparece ahí; su nombre sí viaja en cada
/// venta suya. No pisa el nombre resuelto desde pagos (el
/// llamador lo aplica con putIfAbsent): con pagos, la
/// pantalla pinta el mismo nombre que pintaba antes.
Map<int, String> nombresEnVentasServicio(
    List<Map<String, dynamic>> ventas) {
  final out = <int, String>{};
  for (final v in ventas) {
    final tid = LocalDb.normalizarTelegramId(v['vendedor_id']) ??
        LocalDb.normalizarTelegramId(v['registrado_por']);
    final nombre = '${v['registrado_por_nombre'] ?? ''}'.trim();
    if (tid != null && nombre.isNotEmpty) {
      out.putIfAbsent(tid, () => nombre);
    }
  }
  return out;
}

class CentroComprasScreen extends StatefulWidget {
  const CentroComprasScreen({super.key});
  @override
  State<CentroComprasScreen> createState() => _CentroComprasScreenState();
}

class _CentroComprasScreenState extends State<CentroComprasScreen> {
  var _cargando = true;
  var _filtro = 'todo'; // todo | suplemento | servicio
  // 1.25 T93: período y buscador del Extracto. Los
  // totales de la cabecera son LOS DEL PERÍODO (antes
  // «Total general» mezclaba todo el histórico y no
  // servía para cuadrar ningún período).
  // 20×20 T2 · m045-01: la pantalla abre en el mes en
  // curso (el período que se cuadra), no en «Todo» con
  // los totales históricos primero.
  var _periodo = 'mes'; // hoy | semana | mes | todo
  // DES-TI-04 (aprobada por Jc 2026-11-21): las reglas de
  // cálculo de la cabecera nacen plegadas tras «Cómo se
  // calcula» (regla de la casa: lo ocasional va plegado).
  var _verReglas = false;
  final _busquedaCtrl = TextEditingController();
  var _busqueda = '';
  List<Map<String, dynamic>> _filas = [];
  // Suplementos por id: la foto de las filas (T93).
  Map<int, Map<String, dynamic>> _supPorId = {};
  // 1.36 H-B3 (136-761): el fallo de carga se pinta con
  // reintento, no como «Sin compras».
  String? _errorCarga;

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  /// 1.34 Campo 2 (P-7): gesto del Centro de compras —
  /// alcance de servicios con la regla de Jc y relectura.
  Future<void> _actualizarCompras() async {
    try {
      await refrescoScopeIron('servicios');
    } catch (_) {
      // Sin red: se relee lo local igualmente.
    }
    await _cargar();
  }

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarDatos();
      if (mounted) setState(() => _errorCarga = null);
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted) setState(() => _errorCarga = mensajeErrorAmable(e));
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos() async {
    // 1.39 (G-F-03): lecturas en paralelo. Sin ventana a
    // propósito: el Extracto agrega sobre TODAS las filas y
    // sus períodos (hoy/semana/mes/todo) se filtran en memoria
    // desde esta foto, sin recargar al cambiar de período.
    final espejos = await Future.wait([
      LocalDb.instance.allMirror('ventas_suplementos'),
      LocalDb.instance.allMirror('servicio_ventas'),
      LocalDb.instance.allMirror('suplementos'),
      LocalDb.instance.allMirror('clientes'),
      LocalDb.instance.allMirror('servicio_lotes'),
      LocalDb.instance.allMirror('servicio_botes'),
      LocalDb.instance.allMirror('servicio_pomos'),
    ]);
    final ventas = espejos[0];
    final servicios = espejos[1];
    final suplementos = espejos[2];
    final clientes = espejos[3];
    // v1.13.0 (Extracto): nombre visible del producto en las filas
    // de servicio (venta → lote → bote → suplemento).
    final lotes = espejos[4];
    final botes = espejos[5];
    // P2#6: nombre por pomo_id (servicio_pomos), con fallback a
    // lote_id. El nombre no es un conteo de dosis: no afecta al
    // pomo ciego.
    final pomos = espejos[6];
    final supDePomo = <int, int>{
      for (final p in pomos)
        if ((p['id'] as num?) != null)
          (p['id'] as num).toInt():
              (p['suplemento_id'] as num?)?.toInt() ?? -1,
    };
    bool esAnulada(Map<String, dynamic> v) =>
        (v['anulada'] as num?)?.toInt() == 1 ||
        v['anulada'] == true ||
        (v['anulado'] as num?)?.toInt() == 1 ||
        v['anulado'] == true ||
        '${v['estado'] ?? ''}' == 'anulada';
    // 1.39 (G4-01, BLOQUEANTE): las ventas a cuentas Casa SÍ
    // entran en el Extracto — rectificación de Jc del
    // 2026-11-23: la exención de Casa es SOLO la mensualidad
    // y el acceso; sus ventas se cobran y suman en caja e
    // ingresos como cualquier venta. Antes este archivo las
    // descartaba con un predicado propio (casaIds/esCasa) y
    // el Extracto descuadraba frente a la caja real.
    final boteDeLote = <int, int>{
      for (final l in lotes)
        if ((l['id'] as num?) != null)
          (l['id'] as num).toInt(): (l['bote_id'] as num?)?.toInt() ?? -1,
    };
    final supDeBote = <int, int>{
      for (final b in botes)
        if ((b['id'] as num?) != null)
          (b['id'] as num).toInt():
              (b['suplemento_id'] as num?)?.toInt() ?? -1,
    };
    final nombreSup = <int, String>{};
    for (final s in suplementos) {
      final id = (s['id'] as num?)?.toInt();
      if (id != null) nombreSup[id] = '${s['nombre'] ?? 'Suplemento $id'}';
    }
    final nombreCli = <int, String>{};
    for (final c in clientes) {
      final id = (c['id'] as num?)?.toInt();
      if (id != null) nombreCli[id] = '${c['nombre'] ?? 'Cliente $id'}';
    }
    final db = await LocalDb.instance.db;
    final manualesRaw = await db.query('compras', orderBy: 'fecha DESC');

    final filas = <Map<String, dynamic>>[];
    for (final v in ventas) {
      // P2#6: fuera anuladas (antes se fijaba 'anulada': 0
      // ignorando el origen y se sumaban).
      // ARG136-01: fuera también el fiado PENDIENTE — una
      // venta fiada sin saldar no es dinero cobrado y el
      // Extracto la sumaba al total como si lo fuera (el
      // predicado canónico esFiadoPendienteVenta, el mismo
      // que C5 aplica en filaIngresoDesdeEspejo).
      // G4-01: las ventas a Casa NO se excluyen (ver arriba).
      if (esAnulada(v) || esFiadoPendienteVenta(v)) {
        continue;
      }
      final precio = (v['precio'] as num?)?.toDouble() ?? 0;
      final cant = (v['cantidad'] as num?)?.toInt() ?? 0;
      final total = (v['total'] as num?)?.toDouble() ?? precio * cant;
      final supId = (v['suplemento_id'] as num?)?.toInt();
      final cid = (v['cliente_id'] as num?)?.toInt();
      filas.add({
        'origen': 'suplemento',
        'tipo': 'suplemento',
        'suplemento_id': supId,
        'concepto': supId != null
            ? (nombreSup[supId] ?? 'Suplemento $supId')
            : 'Suplemento',
        'cliente': cid != null
            ? (nombreCli[cid] ?? 'Cliente $cid')
            : '—',
        'monto': total,
        // Corrección 2026-10-26: la venta trae su moneda (el espejo
        // publica la fila entera, moneda incluida). Antes se
        // ignoraba y todo se pintaba CUP.
        // ARG136-01: la lectura pasa por el normalizador de
        // la casa (LocalDb.monedaDe): solo 'USD' explícito
        // es USD; cualquier otra cosa es CUP.
        'moneda': LocalDb.monedaDe(v),
        // P-GES-04: la fila conserva el método de la venta
        // (metodo_pago del espejo) para pintarlo en el detalle.
        'metodo': '${v['metodo_pago'] ?? v['metodo'] ?? ''}',
        'fecha': '${v['fecha'] ?? ''}',
        'anulada': 0,
        'detalle': v,
      });
    }
    // Argón #9 (ALTO parcial): el extracto no suma reversos ni
    // ventas reversadas (ver ventasServicioSinReversos). La pista
    // de auditoría completa sigue en ServiciosScreen.
    for (final v in ventasServicioSinReversos(servicios)) {
      // P2#6: fuera anuladas, igual que en suplementos.
      // ARG136-01: y fuera el fiado pendiente, igual que en
      // suplementos. G4-01: Casa tampoco se excluye aquí.
      if (esAnulada(v) || esFiadoPendienteVenta(v)) {
        continue;
      }
      final precio = (v['precio_unitario'] as num?)?.toDouble() ?? 0;
      final cant = (v['cantidad'] as num?)?.toInt() ?? 0;
      final cid = (v['cliente_id'] as num?)?.toInt();
      final subtipo = '${v['tipo'] ?? 'servicio'}';
      // P2#6: primero por pomo_id; si no hay pomo, fallback al
      // camino viejo (venta → lote → bote → suplemento).
      final supIdPomo =
          supDePomo[(v['pomo_id'] as num?)?.toInt()];
      final boteId = boteDeLote[(v['lote_id'] as num?)?.toInt()];
      final supId = supIdPomo != null && supIdPomo != -1
          ? supIdPomo
          : (boteId == null ? null : supDeBote[boteId]);
      final nombreProd =
          supId == null ? null : nombreSup[supId];
      final concepto = _conceptoServicio(subtipo, cant);
      filas.add({
        'origen': 'servicio',
        'tipo': 'servicio',
        'suplemento_id': supId,
        'concepto': nombreProd == null
            ? concepto
            : '$concepto · $nombreProd',
        'cliente': '${v['cliente_nombre'] ?? ''}'.isNotEmpty
            ? '${v['cliente_nombre']}'
            : (cid != null ? (nombreCli[cid] ?? 'Cliente $cid') : '—'),
        'monto': precio * cant,
        // Servicios (dosis/agua): servicio_ventas no tiene moneda;
        // sus precios son CUP por diseño. ARG136-01: la fila
        // pasa por el mismo normalizador (sin clave moneda
        // devuelve 'CUP').
        'moneda': LocalDb.monedaDe(v),
        'fecha': '${v['fecha'] ?? ''}',
        'anulada': 0,
        'detalle': v,
      });
    }
    for (final m in manualesRaw) {
      filas.add({
        'origen': 'manual',
        'tipo': '${m['tipo']}',
        'concepto': '${m['concepto']}',
        'cliente': '${m['cliente_nombre'] ?? ''}'.isNotEmpty
            ? '${m['cliente_nombre']}'
            : '—',
        'monto': (m['monto'] as num?)?.toDouble() ?? 0,
        // P-GES-04: la compra manual conserva SU método en la
        // fila del extracto (antes se perdía al unificar).
        'metodo': '${m['metodo'] ?? ''}',
        // Compras manuales: el formulario es solo CUP.
        'moneda': 'CUP',
        'fecha': '${m['fecha'] ?? ''}',
        'anulada': (m['anulada'] as int?) ?? 0,
        // F2F-20 (112-06): el motivo de anulación viaja a la fila
        // para que el detalle lo pueda decir.
        'motivo_anulacion': '${m['motivo_anulacion'] ?? ''}',
        'idManual': '${m['id']}',
      });
    }
    filas.sort((a, b) =>
        '${b['fecha']}'.compareTo('${a['fecha']}'));
    if (!mounted) return;
    setState(() {
      _filas = filas;
      _supPorId = {
        for (final s in suplementos)
          if ((s['id'] as num?) != null)
            (s['id'] as num).toInt(): s,
      };
      _cargando = false;
    });
  }

  static String _conceptoServicio(String subtipo, int cant) {
    switch (subtipo) {
      case 'dosis_con_agua':
        return 'Dosis con agua (x$cant)';
      case 'dosis_sin_agua':
        return 'Dosis (x$cant)';
      case 'agua_suelta':
        return 'Agua (x$cant)';
      case 'combo':
        // Subtipo legacy: era la dosis con agua.
        return 'Dosis con agua (x$cant)';
      default:
        return 'Servicio (x$cant)';
    }
  }

  /// Las filas del período elegido (sin el filtro de
  /// tipo ni la búsqueda): la base de los totales.
  List<Map<String, dynamic>> get _delPeriodo => _filas
      .where((f) => filaEnPeriodoExtracto(
          '${f['fecha'] ?? ''}', _periodo, hoyHabanaIso()))
      .toList();

  ResumenExtracto get _resumenPeriodo =>
      resumenExtracto(_delPeriodo);

  List<Map<String, dynamic>> get _visibles {
    var out = _delPeriodo;
    if (_filtro != 'todo') {
      out = out.where((f) => f['tipo'] == _filtro).toList();
    }
    final q = _busqueda.trim().toLowerCase();
    if (q.isNotEmpty) {
      out = out
          .where((f) =>
              '${f['concepto'] ?? ''}'
                  .toLowerCase()
                  .contains(q) ||
              '${f['cliente'] ?? ''}'.toLowerCase().contains(q))
          .toList();
    }
    return out;
  }

  String get _nombrePeriodo => switch (_periodo) {
        'hoy' => 'de hoy',
        'semana' => 'de esta semana',
        'mes' => 'de este mes',
        _ => 'general',
      };

  /// DES-TI-04: el nombre corto del período para el botón
  /// plegado «Período · X».
  String get _nombrePeriodoCorto => switch (_periodo) {
        'hoy' => 'Hoy',
        'semana' => 'Semana',
        'mes' => 'Mes',
        _ => 'Todo',
      };

  /// DES-TI-04: la hoja del período (molde plegado de la
  /// casa, como los filtros de Historial de ventas).
  Future<void> _abrirPeriodo() async {
    final r = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(AppRadio.xl)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Período', style: AppTexto.subtitulo),
              ),
            ),
            for (final (valor, nombre) in const [
              ('hoy', 'Hoy'),
              ('semana', 'Semana'),
              ('mes', 'Mes'),
              ('todo', 'Todo'),
            ])
              ListTile(
                title: Text(nombre),
                trailing: _periodo == valor
                    ? const Icon(Icons.check_rounded,
                        color: AppColores.naranja)
                    : null,
                onTap: () => Navigator.of(ctx).pop(valor),
              ),
          ],
        ),
      ),
    );
    if (r == null || !mounted || r == _periodo) return;
    setState(() => _periodo = r);
  }

  @override
  Widget build(BuildContext context) {
    // P2#6: guarda de dueño en build (antes solo el FAB la tenía).
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Extracto de compras'),
          body: const Center(
              child: Text('Solo el dueño ve esta pantalla.')));
    }
    // 1.49 (A8d-01): las visibles se calculan UNA vez por
    // build y la lista las crea perezosamente (ListView.builder
    // de abajo): antes el Column creaba TODAS las filas — y
    // cada _FotoExtracto lanzaba su foto en initState — en
    // cuanto se abría el Extracto, y se congelaba al crecer
    // el historial.
    final visibles = _visibles;
    return Scaffold(
      // v1.13.0: la vista de ventas se llama Extracto (E4 extendido,
      // no duplicado). El registro manual de compras sigue aquí.
      appBar: appBarIron( 'Extracto de compras'),
      floatingActionButton: AuthService().isOwner
          ? FloatingActionButton.extended(
              onPressed: () async {
                await _registrarManual(context);
                _cargar();
              },
              icon: const Icon(Icons.add_rounded),
              label: const Text('Registrar compra'),
            )
          : null,
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando compras…')
          : _errorCarga != null && _filas.isEmpty
              // 1.36 H-B3 (136-761): fallo de lectura con
              // reintento — no «Sin compras».
              ? EstadoError(
                  titulo: 'No se pudo cargar el extracto',
                  detalle: _errorCarga,
                  onReintentar: () {
                    setState(() {
                      _errorCarga = null;
                      _cargando = true;
                    });
                    _cargar();
                  },
                )
              : RefrescoIron(
              // 1.34 Campo 2 (P-7): el gesto baja el alcance
              // de servicios si los datos están viejos
              // (regla de Jc) y relee; su vacío va en una
              // lista desplazable — antes era un Center
              // fijo y la física del gesto moría en él.
              onRefresh: _actualizarCompras,
              // SL-6 (G05-3): la cabecera y los filtros viven
              // DENTRO del único scroll, al inicio: antes la
              // cabecera quedaba fija sobre la lista y la
              // ahogaba; ahora la lista manda y la cabecera
              // rueda con ella.
              child: ListView.builder(
                // 1.36 H-B3 (136-762): hueco inferior para el
                // FAB extendido (no tapa las últimas filas).
                padding: const EdgeInsets.only(bottom: 96),
                // 1.49 (A8d-01): builder — cabecera y filtros
                // son los ítems 0 y 1 (siguen dentro del único
                // scroll, SL-6) y cada compra se crea solo al
                // entrar en pantalla. El Padding lg que envolvía
                // la columna de filas se reparte: laterales en
                // cada fila, arriba en la primera y abajo en la
                // última — la geometría pintada no cambia.
                itemCount:
                    visibles.isEmpty ? 3 : 2 + visibles.length,
                itemBuilder: (ctx, i) {
                  if (i == 0) return _cabecera();
                  if (i == 1) return _filtros();
                  if (visibles.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(AppEspacio.lg),
                      child:
                          // 1.36 H-B3 (136-762): vacío
                          // CONTEXTUAL (período + filtro +
                          // búsqueda) con salida: limpiar todo.
                          EstadoVacio(
                        sinMarco: true,
                        icono: Icons.receipt_long_rounded,
                        titulo: 'Sin compras',
                        subtitulo:
                            'No hay compras $_nombrePeriodo con '
                            'el filtro y la búsqueda actuales.',
                        textoAccion: 'Limpiar filtros',
                        onAccion: () => setState(() {
                          _filtro = 'todo';
                          _periodo = 'todo';
                          _busqueda = '';
                          _busquedaCtrl.clear();
                        }),
                      ),
                    );
                  }
                  final idx = i - 2;
                  return Padding(
                    padding: EdgeInsets.fromLTRB(
                        AppEspacio.lg,
                        idx == 0 ? AppEspacio.lg : 0,
                        AppEspacio.lg,
                        idx == visibles.length - 1
                            ? AppEspacio.lg
                            : 0),
                    child: _filaCompra(visibles[idx]),
                  );
                },
              ),
            ),
    );
  }

  Widget _cabecera() {
    // 1.49 (A8d-02): el resumen del período se calcula UNA
    // vez por cabecera — el getter refiltra _filas y resume
    // en cada acceso y abajo se tocaba hasta 4 veces por
    // build (condición, total y los dos subtotales).
    final resumen = _resumenPeriodo;
    // 20×20 T2 · m048-03: con un filtro de tipo activo,
    // el TITULAR es el subtotal de ese tipo (el conteo
    // sigue al filtro activo); el total del período baja
    // a la línea de contexto con el otro subtotal.
    final subFiltro = _filtro == 'suplemento'
        ? resumen.suplementos
        : _filtro == 'servicio'
            ? resumen.servicios
            : null;
    final titular = subFiltro ?? resumen.total;
    return Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        color: AppColores.naranja.withValues(alpha: 0.10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1.39 G-A-43: con el período sin movimientos, el
            // total y los subtotales se OCULTAN (antes pintaban
            // «0 CUP» sobre el EstadoVacio «Sin compras»; patrón
            // DES-TI-02 de Historial de ventas). El resumen es
            // cero si ningún monto de ninguna moneda suma.
            if (titular.values.any((v) => v != 0)) ...[
              Text(
                  subFiltro != null
                      ? 'Total $_nombrePeriodo en '
                          '${_filtro == 'suplemento' ? 'Suplementos' : 'Servicios'}: '
                          '${textoMontosPorMoneda(subFiltro)}'
                      : _periodo == 'todo'
                          ? 'Total general: ${textoMontosPorMoneda(resumen.total)}'
                          : 'Total $_nombrePeriodo: ${textoMontosPorMoneda(resumen.total)}',
                  style: AppTexto.titulo),
              const SizedBox(height: 4),
              Text(
                  subFiltro != null
                      ? '${_periodo == 'todo' ? 'Total general' : 'Total $_nombrePeriodo'}: '
                          '${textoMontosPorMoneda(resumen.total)} · '
                          'Subtotal ${_filtro == 'suplemento' ? 'Servicios' : 'Suplementos'}: '
                          '${textoMontosPorMoneda(_filtro == 'suplemento' ? resumen.servicios : resumen.suplementos)}'
                      : 'Subtotal Suplementos: '
                          '${textoMontosPorMoneda(resumen.suplementos)} · '
                          'Subtotal Servicios: '
                          '${textoMontosPorMoneda(resumen.servicios)}',
                  style: AppTexto.cuerpo),
            ],
            // DES-TI-04: el párrafo de reglas (3 líneas
            // permanentes) se pliega tras este botón; los
            // totales — el dato — se quedan siempre.
            InkWell(
              onTap: () => setState(() => _verReglas = !_verReglas),
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Cómo se calcula',
                        style: AppTexto.secundario.copyWith(
                            color: AppColores.naranja,
                            fontWeight: FontWeight.w600)),
                    Icon(
                        _verReglas
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: 18,
                        color: AppColores.naranja),
                  ],
                ),
              ),
            ),
            if (_verReglas)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  'Las anuladas no suman. Los totales son del período '
                  'elegido; con un filtro de tipo, el titular es el '
                  'subtotal de ese tipo (la búsqueda solo recorta '
                  'la lista). Las ventas del turno aparecen '
                  'solas; desde aquí solo se registran compras fuera '
                  'del turno.',
                  style: AppTexto.secundario,
                ),
              ),
          ],
        ),
    );
  }

  Widget _filtros() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'todo', label: Text('Todo')),
                ButtonSegment(
                    value: 'suplemento', label: Text('Suplementos')),
                ButtonSegment(
                    value: 'servicio', label: Text('Servicios')),
              ],
              selected: {_filtro},
              onSelectionChanged: (s) =>
                  setState(() => _filtro = s.first),
            ),
            const SizedBox(height: AppEspacio.sm),
            // 1.25 T93: el período del Extracto.
            // DES-TI-04 (aprobada por Jc 2026-11-21): el
            // período va PLEGADO tras su botón, que nombra
            // el activo — sobre la lista queda un solo
            // segmento permanente (el de tipo).
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                icon: const Icon(IconosCasa.filtros, size: 16),
                label: Text('Período · $_nombrePeriodoCorto',
                    style: AppTexto.metadato),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppEspacio.md,
                      vertical: AppEspacio.sm),
                  shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.circular(AppRadio.lg),
                  ),
                ),
                onPressed: _abrirPeriodo,
              ),
            ),
            const SizedBox(height: AppEspacio.sm),
            CampoTexto(
              controller: _busquedaCtrl,
              hint: 'Buscar por producto o cliente…',
              icono: Icons.search_rounded,
              onChanged: (v) => setState(() => _busqueda = v),
            ),
          ],
        ),
      );

  Widget _filaCompra(Map<String, dynamic> f) {
    final anulada = f['anulada'] == 1;
    final esManual = f['origen'] == 'manual';
    final sup = _supPorId[(f['suplemento_id'] as num?)?.toInt()];
    return Card(
      child: ListTile(
        // 1.25 T93: la fila lleva la foto del producto
        // cuando la venta lo resuelve (suplemento o
        // dosis de un pomo); si no, el icono de siempre.
        leading: sup != null
            ? _FotoExtracto(sup: sup, anulada: anulada)
            : Icon(
                f['tipo'] == 'servicio'
                    ? Icons.fitness_center_rounded
                    : Icons.shopping_bag_rounded,
                color: anulada
                    ? AppColores.textoSecundario(context)
                    : AppColores.naranja),
        title: Text(
            '${f['concepto']}'
            '${esManual ? ' (Manual)' : ''}'
            '${anulada ? ' — ANULADA' : ''}',
            style: TextStyle(
                // F2F-20 (112-05): la anulada se señala también con
                // el color de error, no solo con el tachado.
                color: anulada ? AppColores.errorTexto(context) : null,
                decoration:
                    anulada ? TextDecoration.lineThrough : null)),
        // SL-6 (G05-6): la fecha sale con fmtFecha, nunca
        // la ISO cruda.
        subtitle:
            Text('${fmtFecha(f['fecha'] as String?)} · ${f['cliente'] ?? '—'}'),
        trailing: Text(
            '${fmtMonto((f['monto'] as num).toDouble())} ${f['moneda'] ?? 'CUP'}',
            style: AppTexto.cuerpo),
        onTap: () => _detalle(f),
      ),
    );
  }

  Future<void> _detalle(Map<String, dynamic> f) async {
    final esManual = f['origen'] == 'manual';
    // 1.36 H-B3 (136-761): «Ir a la venta» solo se ofrece si
    // la fila tiene un destino válido — antes el botón salía
    // siempre y con destino null no hacía nada.
    final destino = destinoVentaExtracto(f);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: '${f['concepto']}',
        iconoTitulo: Icons.receipt_long_rounded,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Fecha: ${fmtFecha(f['fecha'] as String?)}'),
            Text('Cliente: ${f['cliente'] ?? '—'}'),
            Text(
                'Monto: ${fmtMonto((f['monto'] as num).toDouble())} ${f['moneda'] ?? 'CUP'}',
                style: AppTexto.subtitulo),
            // F2F-20 (112-06): el detalle dice el motivo de la
            // anulación cuando la fila lo trae.
            if (f['anulada'] == 1 &&
                '${f['motivo_anulacion'] ?? ''}'.trim().isNotEmpty)
              Text('Motivo de anulación: ${f['motivo_anulacion']}',
                  style: TextStyle(color: AppColores.errorTexto(ctx))),
            // P-GES-04: el detalle pinta el método cuando la
            // fila lo trae; sin método conocido se dice, no se
            // inventa «efectivo».
            Text('Método: ${switch ('${f['metodo'] ?? ''}') {
              'efectivo' => 'Efectivo',
              'transferencia' => 'Transferencia',
              _ => 'Sin método registrado',
            }}'),
            Text('Origen: ${esManual ? 'Manual (Panel)' : 'Venta del turno'}'),
            if (!esManual)
              const Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                child: Text(
                  'Las ventas del turno se corrigen desde su pantalla, '
                  'no desde aquí, para no duplicar los flujos de '
                  'reverso. Toca «Ir a la venta» para abrirla en su '
                  'pantalla.',
                  style: AppTexto.secundario,
                ),
              ),
          ],
        ),
        acciones: [
          if (esManual && f['anulada'] != 1)
            TextButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await _anularManual(f['idManual'] as String);
                  _cargar();
                },
                child: Text('Anular con motivo',
                    // 1.36 H-B3 (136-762): token de error
                    // adaptable, no Colors.red directo.
                    style:
                        TextStyle(color: AppColores.errorTexto(ctx)))),
          if (!esManual && destino != null)
            TextButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await _irAVenta(f);
                },
                child: const Text('Ir a la venta')),
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cerrar')),
        ],
      ),
    );
  }

  /// Abre la venta del Extracto en su pantalla, resaltada (4/25).
  /// Servicios: la pantalla carga sus propios datos (10/25); el
  /// Extracto es solo dueño, así que no se filtra por rol.
  Future<void> _irAVenta(Map<String, dynamic> f) async {
    final destino = destinoVentaExtracto(f);
    if (destino == null || !mounted) return;
    if (destino.pantalla == 'historial_ventas') {
      await Navigator.push(
        context,
        RutaIron(
          builder: (_) => HistorialVentasScreen(resaltarId: destino.id),
        ),
      );
      // 1.36 H-B3 (136-761): al volver del historial se
      // recarga el extracto (pudo anularse algo allí).
      if (mounted) _cargar();
      return;
    }
    // Yunque Exhaustivo D-01: nada de barrer `pagos`. Los
    // nombres se resuelven SOLO para los telegram ids
    // implicados en las ventas de servicio a mostrar (y los
    // titulares de pomos), por la vía indexada que ya usa
    // Servicios; el vendedor sin pagos registrados se
    // resuelve con el nombre que trae su propia venta.
    final espejosServ = await Future.wait([
      LocalDb.instance.allMirror('servicio_ventas'),
      LocalDb.instance.allMirror('servicio_pomos'),
    ]);
    final ventasServ = espejosServ[0];
    final pomosServ = espejosServ[1];
    final personas = await LocalDb.instance.nombresPorTelegramIds(
        tidsImplicadosServicios(ventasServ, pomosServ));
    for (final e in nombresEnVentasServicio(ventasServ).entries) {
      personas.putIfAbsent(e.key, () => e.value);
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      RutaIron(
        builder: (_) => ServiciosHistorialScreen(
          esDueno: true,
          personas: personas,
          resaltarId: destino.id,
        ),
      ),
    );
    // 1.36 H-B3 (136-761): recarga también al volver del
    // historial de servicios.
    if (mounted) _cargar();
  }

  Future<void> _anularManual(String id) async {
    final motivo = await showDialog<String>(
      context: context,
      builder: (ctx) => const _DialogoAnularCompra(),
    );
    if (motivo == null || !mounted) return;
    // 1.36 H-B3 (136-761): la anulación va con red — si la
    // escritura local falla, se avisa y la fila queda como
    // estaba (antes el diálogo ya había cerrado y el fallo
    // moría en silencio tras la transacción).
    try {
      final db = await LocalDb.instance.db;
      // 20×20 T5 · m049b-05: la anulación exige la fila
      // AÚN no anulada y comprueba las filas afectadas:
      // anular dos veces (doble toque, dos dispositivos)
      // encolaba dos ops y pisaba el motivo de la
      // primera sin que nadie lo viera.
      var filas = 0;
      await db.transaction((txn) async {
        filas = await txn.update(
            'compras',
            {'anulada': 1, 'motivo_anulacion': motivo},
            where: 'id=? AND (anulada IS NULL OR anulada=0)',
            whereArgs: [id]);
        if (filas == 0) return;
        await LocalDb.instance.queueOp(
          opUuid: const Uuid().v4(),
          tipo: 'anular_compra',
          payload: {'id': id, 'motivo': motivo},
          txn: txn,
        );
      });
      if (filas == 0) {
        if (mounted) {
          mostrarSnack(context,
              'Esa compra ya estaba anulada: no se tocó nada.',
              significado: SignificadoChip.alerta);
        }
        return;
      }
    } catch (e) {
      AppLog.error('centro_compras', 'anular_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context, 'No se pudo anular la compra.',
            significado: SignificadoChip.error);
      }
      return;
    }
    if (!mounted) return;
    mostrarSnack(context, 'Compra anulada', significado: SignificadoChip.exito);
    // Argón #9 (BAJO): sin push, la op quedaba estancada hasta que
    // otra pantalla disparara un push.
    // ARG136-08: por la vía que consume el error a propósito.
    SyncEngine.instance.pushEnSegundoPlano();
  }

  Future<void> _registrarManual(BuildContext context) async {
    final datos = await showDialog<_DatosCompraManual>(
      context: context,
      builder: (ctx) =>
          _DialogoRegistrarCompraManual(alElegirCliente: _elegirCliente),
    );
    if (datos == null || !context.mounted) return;
    final fechaSel = datos.fecha;
    final tipo = datos.tipo;
    final clienteNombre = datos.clienteNombre;
    final clienteId = datos.clienteId;
    final monto =
        double.tryParse(datos.monto.trim().replaceAll(',', '.'));
    String? error;
    if (datos.concepto.trim().isEmpty) {
      error = 'Falta el concepto.';
    } else if (monto == null || !monto.isFinite || monto <= 0) {
      // Autoauditoría 1.22 #2 (clase N-2): NaN/Infinity no son
      // <= 0 y llegaban a la fila local y al payload de la op.
      error = 'Monto inválido.';
    } else if (DateTime.tryParse(fechaSel) == null) {
      error = 'Fecha inválida.';
    }
    if (error != null) {
      if (!context.mounted) return;
      mostrarSnack(context, error, significado: SignificadoChip.error);
      return;
    }
    final id = const Uuid().v4();
    final ts = isoHabana(ahoraHabana());
    // 1.39 G-A-42: red de error espejo de _anularManual
    // (136-761): el diálogo ya cerró; si la escritura local
    // falla, se avisa en vez de morir en silencio (el dueño
    // podía duplicar la compra al reintentar sin saber).
    try {
      final db = await LocalDb.instance.db;
      await db.transaction((txn) async {
      await txn.insert('compras', {
        'id': id,
        'tipo': tipo,
        'concepto': datos.concepto.trim(),
        'monto': monto,
        'fecha': fechaSel,
        'cliente_id': clienteId,
        'cliente_nombre': clienteNombre ?? '',
        // P-GES-04: el método VERDADERO elegido en el
        // diálogo, no el 'efectivo' hardcodeado de antes.
        'metodo': datos.metodo,
        'anulada': 0,
        'motivo_anulacion': null,
        'creada_ts': ts,
        'op_uuid': null,
      });
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'upsert_compra',
        // P-GES-04: el método viaja en la op como metodo_pago.
        payload: payloadUpsertCompra(
          id: id,
          tipo: tipo,
          concepto: datos.concepto.trim(),
          monto: monto!,
          fecha: fechaSel,
          metodo: datos.metodo,
          clienteId: clienteId,
          clienteNombre: clienteNombre,
        ),
        txn: txn,
      );
      });
    } catch (e) {
      AppLog.error('centro_compras', 'registrar_fallo', d: '$e');
      if (!context.mounted) return;
      mostrarSnack(context, 'No se pudo registrar la compra.',
          significado: SignificadoChip.error);
      return;
    }
    if (!context.mounted) return;
    mostrarSnack(context, 'Compra registrada', significado: SignificadoChip.exito);
    // Argón #9 (BAJO): sin push, la op quedaba estancada hasta que
    // otra pantalla disparara un push.
    // ARG136-08: por la vía que consume el error a propósito.
    SyncEngine.instance.pushEnSegundoPlano();
  }

  /// 1.25 T32: devuelve id Y nombre del cliente elegido;
  /// (id: null, nombre: '') = «Sin cliente» explícito;
  /// null = diálogo cerrado sin elegir (no cambia nada).
  Future<({int? id, String nombre})?> _elegirCliente(
      BuildContext context) async {
    final todos = await listaClientes('');
    return showDialog<({int? id, String nombre})>(
      context: context,
      builder: (ctx) => _DialogoElegirClienteCompras(todos: todos),
    );
  }
}

/// 1.30 (Oleada 7, clase B): diálogo «Anular compra» como
/// StatefulWidget propio: posee y dispone su controlador
/// (antes se creaba en el llamador y nunca se liberaba).
/// Devuelve el motivo (vacío = null) o null si se cancela.
class _DialogoAnularCompra extends StatefulWidget {
  const _DialogoAnularCompra();

  @override
  State<_DialogoAnularCompra> createState() =>
      _DialogoAnularCompraState();
}

class _DialogoAnularCompraState extends State<_DialogoAnularCompra> {
  final _motivoCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _motivoCtrl.addListener(_repintar);
  }

  void _repintar() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _motivoCtrl.removeListener(_repintar);
    _motivoCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 1.36 H-B3 (136-761): «Anular» nace DESHABILITADO sin
    // motivo — antes un motivo vacío devolvía null y se leía
    // como «canceló», sin aviso.
    final valido = _motivoCtrl.text.trim().isNotEmpty;
    return DialogoApp(
      titulo: 'Anular compra',
      iconoTitulo: Icons.cancel_rounded,
      contenido: TextField(
          controller: _motivoCtrl,
          decoration: const InputDecoration(
              hintText: 'Motivo de la anulación',
              border: OutlineInputBorder())),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context, null),
            child: const Text('Cancelar')),
        FilledButton(
            onPressed: valido
                ? () => Navigator.pop(
                    context, _motivoCtrl.text.trim())
                : null,
            child: const Text('Anular')),
      ],
    );
  }
}

/// Datos que devuelve el diálogo de compra manual al guardar.
/// P-GES-04 (1.48): [metodo] es el método VERDADERO de la
/// compra ('efectivo' | 'transferencia'), elegido en el
/// diálogo — antes la fila nacía siempre con 'efectivo'
/// hardcodeado y la op ni lo llevaba.
typedef _DatosCompraManual = ({
  String concepto,
  String monto,
  String fecha,
  String tipo,
  String metodo,
  int? clienteId,
  String? clienteNombre,
});

/// P-GES-04: payload de la op `upsert_compra` — el método
/// viaja con los DOS nombres que conviven en el sistema:
/// `metodo` (el que la pieza B06-P1 nombra para esta op y el
/// de la columna local) y `metodo_pago` (el del resto de ops
/// de dinero). (Contrato vivo verificado el 2026-12-10: el
/// servidor aún NO lo persiste en compras_manuales — ver la
/// bandera del informe del carril; la app ya lo envía.)
Map<String, dynamic> payloadUpsertCompra({
  required String id,
  required String tipo,
  required String concepto,
  required double monto,
  required String fecha,
  required String metodo,
  int? clienteId,
  String? clienteNombre,
}) =>
    {
      'id': id,
      'tipo': tipo,
      'concepto': concepto,
      'monto': monto,
      'fecha': fecha,
      'metodo': metodo,
      'metodo_pago': metodo,
      'cliente_id': clienteId,
      'cliente_nombre': clienteNombre ?? '',
    };

/// 1.30 (Oleada 7, clase B): diálogo «Registrar compra
/// manual» como StatefulWidget propio: posee y dispone sus
/// controladores y su estado (fecha, tipo, cliente) — antes
/// vivían en el llamador y los controladores nunca se
/// liberaban. El selector de cliente sigue siendo el del
/// llamador, inyectado por [alElegirCliente].
class _DialogoRegistrarCompraManual extends StatefulWidget {
  final Future<({int? id, String nombre})?> Function(BuildContext)
      alElegirCliente;
  const _DialogoRegistrarCompraManual(
      {required this.alElegirCliente});

  @override
  State<_DialogoRegistrarCompraManual> createState() =>
      _DialogoRegistrarCompraManualState();
}

class _DialogoRegistrarCompraManualState
    extends State<_DialogoRegistrarCompraManual> {
  final _conceptoCtrl = TextEditingController();
  final _montoCtrl = TextEditingController();
  // 1.25 T93: la fecha se ELIGE en un selector, no se
  // teclea «AAAA-MM-DD» (el texto libre era la única
  // validación que fallaba al registrar a mano).
  var _fechaSel = hoyHabanaIso();
  var _tipo = 'suplemento';
  // P-GES-04: método SIN preselección — Guardar no se
  // habilita hasta elegir Efectivo o Transferencia (nunca
  // mixto, nunca «efectivo» por defecto en silencio).
  String? _metodo;
  String? _clienteNombre;
  // 1.25 T32: el id viaja con el nombre (antes solo el
  // nombre y la fila nacía con cliente_id null: huérfana).
  int? _clienteId;

  @override
  void dispose() {
    _conceptoCtrl.dispose();
    _montoCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Registrar compra manual',
      iconoTitulo: Icons.receipt_long_rounded,
      contenido: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Solo para compras fuera del turno. Las ventas del '
              'turno ya aparecen solas en el Extracto.',
              style: AppTexto.secundario,
            ),
            const SizedBox(height: 8),
            SelectorIronForm<String>(
              valorInicial: _tipo,
              etiqueta: 'Tipo',
              opciones: const [
                OpcionSelector('suplemento', 'Suplemento'),
                OpcionSelector('servicio', 'Servicio'),
              ],
              alCambiar: (v) => setState(() => _tipo = v ?? _tipo),
            ),
            const SizedBox(height: 8),
            TextField(
                controller: _conceptoCtrl,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                    labelText: 'Concepto (ej: Whey 2 lb)',
                    border: OutlineInputBorder())),
            const SizedBox(height: 8),
            // 1.32 (O2F2, Pieza 4): el importe de la compra
            // manual también se compone con el pad; el
            // guardado valida el texto como siempre.
            CampoMontoPad(
              etiqueta: 'Monto (CUP)',
              valor: _montoCtrl.text,
              sufijo: 'CUP',
              onTap: () async {
                final v = await mostrarHojaMontoPad(
                  context,
                  titulo: 'Monto de la compra (CUP)',
                  valorInicial: _montoCtrl.text,
                  sufijo: 'CUP',
                );
                if (v == null || !mounted) return;
                _montoCtrl.text = v;
                setState(() {});
              },
            ),
            const SizedBox(height: 8),
            // P-GES-04: selector de método obligatorio.
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('Método de pago:'),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                ChoiceChip(
                  label: const Text('Efectivo'),
                  avatar:
                      const Icon(Icons.payments_rounded, size: 18),
                  selected: _metodo == 'efectivo',
                  onSelected: (_) =>
                      setState(() => _metodo = 'efectivo'),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Transferencia'),
                  avatar:
                      const Icon(Icons.smartphone_rounded, size: 18),
                  selected: _metodo == 'transferencia',
                  onSelected: (_) =>
                      setState(() => _metodo = 'transferencia'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.calendar_month_rounded,
                  size: 18),
              // 1.36 H-B3 (136-762): la fecha se muestra con
              // fmtFecha, no la ISO cruda.
              label: Text('Fecha: ${fmtFecha(_fechaSel)}'),
              onPressed: () async {
                final hoy = ahoraHabana();
                final elegida = await showDatePicker(
                  context: context,
                  initialDate:
                      DateTime.tryParse(_fechaSel) ?? hoy,
                  firstDate: DateTime(2024, 1, 1),
                  lastDate:
                      DateTime(hoy.year, hoy.month, hoy.day),
                );
                if (elegida != null) {
                  setState(() {
                    _fechaSel =
                        '${elegida.year.toString().padLeft(4, '0')}-'
                        '${elegida.month.toString().padLeft(2, '0')}-'
                        '${elegida.day.toString().padLeft(2, '0')}';
                  });
                }
              },
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () async {
                final elegido =
                    await widget.alElegirCliente(context);
                if (elegido != null) {
                  setState(() {
                    _clienteId = elegido.id;
                    _clienteNombre = elegido.nombre.isEmpty
                        ? null
                        : elegido.nombre;
                  });
                }
              },
              child: Text(_clienteNombre == null
                  ? 'Elegir cliente (opcional)'
                  : 'Cliente: $_clienteNombre'),
            ),
          ],
        ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        // 1.36 H-B3 (136-762): la validación vive DENTRO del
        // diálogo — Guardar nace deshabilitado hasta que
        // concepto y monto son válidos (antes validaba el
        // llamador tras cerrar y lo escrito se perdía).
        FilledButton(
            onPressed: _conceptoCtrl.text.trim().isNotEmpty &&
                    _metodo != null &&
                    (double.tryParse(_montoCtrl.text
                                .trim()
                                .replaceAll(',', '.')) ??
                            0) >
                        0
                ? () => Navigator.pop(context, (
                      concepto: _conceptoCtrl.text,
                      monto: _montoCtrl.text,
                      fecha: _fechaSel,
                      tipo: _tipo,
                      metodo: _metodo!,
                      clienteId: _clienteId,
                      clienteNombre: _clienteNombre,
                    ))
                : null,
            child: const Text('Guardar')),
      ],
    );
  }
}

/// 1.30 (Oleada 7, clase B): selector de cliente de Compras
/// como StatefulWidget propio: posee y dispone el
/// controlador del filtro (antes se creaba en el llamador y
/// nunca se liberaba). Devuelve (id, nombre); «Sin cliente»
/// devuelve (id: null, nombre: ''); cerrar sin elegir, null.
class _DialogoElegirClienteCompras extends StatefulWidget {
  final List<Map<String, dynamic>> todos;
  const _DialogoElegirClienteCompras({required this.todos});

  @override
  State<_DialogoElegirClienteCompras> createState() =>
      _DialogoElegirClienteComprasState();
}

class _DialogoElegirClienteComprasState
    extends State<_DialogoElegirClienteCompras> {
  final _filtro = TextEditingController();

  @override
  void dispose() {
    _filtro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _filtro.text.trim().toLowerCase();
    final visibles = q.isEmpty
        ? widget.todos
        : widget.todos
            .where((c) =>
                '${c['nombre'] ?? ''}'.toLowerCase().contains(q))
            .toList();
    return DialogoApp(
      titulo: 'Elegir cliente',
      iconoTitulo: Icons.person_rounded,
      contenido: SizedBox(
        width: double.maxFinite,
        height: 380,
        child: Column(
          children: [
            TextField(
              controller: _filtro,
              decoration: const InputDecoration(
                  hintText: 'Filtrar por nombre',
                  border: OutlineInputBorder()),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Expanded(
              // 1.36 H-B3 (136-762): sin coincidencias hay un
              // estado vacío, no 380 dp en blanco.
              child: visibles.isEmpty
                  ? const EstadoVacio(
                      sinMarco: true,
                      icono: Icons.search_off_rounded,
                      titulo: 'Sin coincidencias',
                      subtitulo:
                          'Ningún cliente coincide con ese filtro.',
                    )
                  : ListView.builder(
                      // 1.49 (A8d-06): construcción perezosa del
                      // selector (antes, todas las filas por build).
                      itemCount: visibles.length,
                      itemBuilder: (_, i) {
                        final c = visibles[i];
                        return ListTile(
                          // F2F-20 (112-10): sin dense — la fila de
                          // cliente se toca con la altura de la casa.
                          title: Text('${c['nombre'] ?? ''}'),
                          onTap: () => Navigator.pop(context, (
                                id: (c['id'] as num?)?.toInt(),
                                nombre: '${c['nombre'] ?? ''}',
                              )),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      acciones: [
        TextButton(
            onPressed: () =>
                Navigator.pop(context, (id: null, nombre: '')),
            child: const Text('Sin cliente')),
      ],
    );
  }
}


/// 1.25 T93: miniatura del producto en las filas del
/// Extracto (mismo resolver que el catálogo; futuro en
/// el State, nunca dentro del build).
// 1.49 (A8d-12): la resolución vive en FotoResueltaSuplemento;
// aquí queda solo la presentación.
class _FotoExtracto extends StatelessWidget {
  final Map<String, dynamic> sup;
  final bool anulada;
  const _FotoExtracto({required this.sup, required this.anulada});

  @override
  Widget build(BuildContext context) {
    return FotoResueltaSuplemento(
      sup: sup,
      builder: (ctx, f, estado, error) {
        // 1.36 H-B3 (136-762): el error de foto se distingue
        // de «sin foto» y la imagen entra con fundido.
        if (error != null) {
          return SizedBox(
            width: 40,
            height: 40,
            child: Container(
              color: AppColores.superficieHundida(ctx),
              alignment: Alignment.center,
              child: Icon(Icons.broken_image_rounded,
                  size: 20, color: AppColores.errorTexto(ctx)),
            ),
          );
        }
        if (estado != ConnectionState.done) {
          // F2F-20 (112-04): mientras la foto carga, caja neutra —
          // el placeholder de «sin foto» no se pinta como definitivo.
          return SizedBox(
            width: 40,
            height: 40,
            child: Container(color: AppColores.superficieHundida(ctx)),
          );
        }
        if (f == null) {
          // SL-6 (G05-13): sin foto, la marca única de la
          // casa (PlaceholderSuplemento), no el icono de
          // bolsa que solo salía aquí.
          return const SizedBox(
            width: 40,
            height: 40,
            child: PlaceholderSuplemento(
                alto: 40, radio: AppRadio.sm, tamanoIcono: 20),
          );
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(AppRadio.sm),
          child: Image(
            image: providerFotoAcotada(FileImage(f), ancho: 200),
            width: 40,
            height: 40,
            fit: BoxFit.cover,
            frameBuilder: (_, child, frame, __) => AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: AppMovimiento.corta,
              child: child,
            ),
            errorBuilder: (_, __, ___) => Container(
              width: 40,
              height: 40,
              color: AppColores.superficieHundida(ctx),
              alignment: Alignment.center,
              child: Icon(Icons.broken_image_rounded,
                  size: 20, color: AppColores.errorTexto(ctx)),
            ),
          ),
        );
      },
    );
  }
}
