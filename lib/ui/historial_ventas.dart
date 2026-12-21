// Historial de ventas de suplementos.
//
// - Dueño: ve todas las ventas (quién vendió qué, cuándo, a cuánto).
// - Entrenador (v1.2.1, `soloMias: true`): ve solo SU propio historial.
// Las ventas con precio diferente al oficial se destacan en ámbar.
// Totales separados por moneda (CUP y USD no se mezclan).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../negocio.dart';
import '../errores_sync.dart';
import 'exportar_excel.dart';
import '../auth.dart';
import '../localdb.dart';
import '../sync.dart';
import '../tiempo.dart';
import '../cliente_protegido.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'hoja_accion.dart';
import 'tarjetas_wa.dart';
import '../app_log.dart';

/// 1.50 A8e-17: normalizador ÚNICO de una venta del
/// historial — precio/cantidad/total/ids/moneda se leen en
/// UN sitio. Antes cinco sitios reparseaban la fila a mano
/// con pequeñas divergencias (la moneda, `via_inscripcion`)
/// y totales/fila/recibo podían discrepar entre sí.
({int? id, int? suplementoId, int? clienteId, double precio,
    int cantidad, double total, String moneda})
    ventaHistorialNormalizada(Map<String, dynamic> v) {
  final precio = (v['precio'] as num?)?.toDouble() ?? 0;
  final cantidad = (v['cantidad'] as num?)?.toInt() ?? 0;
  return (
    id: SyncEngine.enteroTolerante(v['id']),
    suplementoId: SyncEngine.enteroTolerante(v['suplemento_id']),
    clienteId: SyncEngine.enteroTolerante(v['cliente_id']) ??
        SyncEngine.enteroTolerante(v['fiado_cliente_id']),
    precio: precio,
    cantidad: cantidad,
    total: (v['total'] as num?)?.toDouble() ?? precio * cantidad,
    moneda: LocalDb.monedaDe(v),
  );
}

/// Totales del historial excluyendo ventas de clientes protegidos
/// (Argón #9, ALTO). La tarjeta ya oculta fecha y total de la venta
/// protegida, pero _totales() sumaba todas las filas: con pocas
/// ventas, el total superior revelaba el monto oculto. Para el dueño
/// (esDueno: true) no se excluye nada. El conteo de ventas no se
/// toca (no revela montos). PURO.
({double cup, double usd}) totalesHistorialVentas(
    List<Map<String, dynamic>> ventas,
    Map<int, Map<String, dynamic>> clientesPorId, {
    bool esDueno = false,
    Set<int> anuladasPendientes = const {},
  }) {
  var cup = 0.0;
  var usd = 0.0;
  for (final v in ventas) {
    // Yunque 4 (L5-4): lo anulado no suma — la fila con la
    // marca en su JSON (esVentaAnulada, la regla del Excel)
    // y la venta cuya anulación sigue viva en cola (la
    // pantalla ya calcula el conjunto para el chip; el
    // total decía lo contrario que la fila).
    final n = ventaHistorialNormalizada(v);
    final idVenta = n.id;
    if (idVenta != null && anuladasPendientes.contains(idVenta)) {
      continue;
    }
    if (esVentaAnulada(v)) continue;
    // 1.49 DIN2-4-22 (c): UN solo criterio de protección en la
    // pantalla — el de la fila (P-GES-57, ventaHistorialProtegida:
    // marca de la venta, ficha en el mapa o AUSENTE = protegido
    // para el no-dueño). Antes los totales solo excluían si el
    // cliente estaba en el mapa: el ausente sumaba y el
    // entrenador infería el importe protegido por el total.
    if (ventaHistorialProtegida(v, clientesPorId, esDueno: esDueno)) {
      continue;
    }
    // D2-09: moneda normalizada (LocalDb.monedaDe), vía el
    // normalizador único (A8e-17).
    if (n.moneda == 'USD') {
      usd += n.total;
    } else {
      cup += n.total;
    }
  }
  return (cup: cup, usd: usd);
}

/// Yunque Exhaustivo D-05 (PURO): lectura tolerante de
/// `promo_mes` de una venta de suplementos, con el MISMO
/// patrón que este archivo usa para `es_fiado`
/// (`== 1 || == true`). Es el ÚNICO punto de lectura del
/// flag en la pantalla: antes los tres lectores hacían
/// `(v['promo_mes'] as int?) == 1` y, si la fila trajera el
/// flag como bool, el cast lanzaba TypeError y rompía la
/// fila/el comprobante en vez de degradar.
bool ventaConPromo(Map<String, dynamic> v) =>
    v['promo_mes'] == 1 || v['promo_mes'] == true;

/// Autoauditoría 1.22 #2 (D2-10): encola la anulación de una
/// venta UNA sola vez. Dentro de una transacción re-verifica
/// que no exista ya una op viva `anular_venta_suplemento` para
/// la misma venta; devuelve false si ya la había (nada escrito).
Future<bool> encolarAnulacionVenta(int ventaId) async {
  final db = LocalDb.instance;
  final conn = await db.db;
  return conn.transaction((txn) async {
    final vivas = await txn.query('ops_queue',
        columns: ['payload'],
        where: "tipo = 'anular_venta_suplemento' "
            "AND estado NOT IN ('aplicada', 'rechazada')");
    for (final o in vivas) {
      try {
        final p =
            jsonDecode(o['payload'] as String) as Map<String, dynamic>;
        if ((p['venta_id'] as num?)?.toInt() == ventaId) return false;
      } catch (_) {}
    }
    await db.queueOp(
      opUuid: const Uuid().v4(),
      tipo: 'anular_venta_suplemento',
      payload: {'venta_id': ventaId},
      txn: txn,
    );
    return true;
  });
}

/// 1.34 (cabo C5): el VENDEDOR de una venta de suplementos.
/// Desde la fase de servidor C5 son columnas separadas:
/// `vendedor_id` es quien vendió y `registrado_por` quien
/// registra/cobra (cuando un fiado lo salda otro, el
/// registrado_por cambia y la venta parecía ajena en «Mis
/// ventas»). Manda el vendedor; el registrador es solo el
/// respaldo de las filas viejas sin vendedor. Mismo
/// criterio que servicio_ventas en servicios_historial y
/// mi_nomina. PURO.
int? vendedorVentaSuplementoId(Map<String, dynamic> v) =>
    LocalDb.normalizarTelegramId(v['vendedor_id']) ??
    LocalDb.normalizarTelegramId(v['registrado_por']);

/// Nombre visible del vendedor de la venta (cabo C5):
/// con vendedor propio manda SU nombre (o su id si el
/// nombre no vino: jamás el del registrador, que es el
/// error que se corrige); sin vendedor, el criterio de
/// siempre (registrado_por_nombre, registrado_por, '?').
/// PURO.
String nombreVendedorVentaSuplemento(Map<String, dynamic> v) {
  // P-GES-57: el nombre del vendedor NUNCA cae al telegram
  // id crudo ni a «?» — esta función alimenta también el
  // recibo EXTERNO de WhatsApp, y un id interno (o un «?»
  // sin nombre) no puede salir del teléfono.
  final vendId = LocalDb.normalizarTelegramId(v['vendedor_id']);
  if (vendId != null) {
    final n = '${v['vendedor_nombre'] ?? ''}'.trim();
    return n.isNotEmpty ? n : 'Vendedor';
  }
  final r = '${v['registrado_por_nombre'] ?? ''}'.trim();
  if (r.isNotEmpty) return r;
  return 'Vendedor';
}

/// P-GES-57: ¿la venta del historial es de un cliente
/// protegido para quien mira? La protección se resuelve SIN
/// depender de que la ficha del cliente esté en el mapa
/// cargado: manda la marca que la propia venta traiga; con
/// cliente en el mapa, la de su ficha; y si la venta nombra
/// un cliente que NO está en el mapa, un no-dueño no puede
/// comprobar que no sea protegido → se falla CERRADO (se
/// oculta), como manda la doctrina de cliente_protegido.
/// PURO.
bool ventaHistorialProtegida(
  Map<String, dynamic> v,
  Map<int, Map<String, dynamic>> clientesPorId, {
  required bool esDueno,
}) {
  if (esDueno) return false;
  if (v.containsKey('protegido') || v.containsKey('comprador_protegido')) {
    return clienteEstaProtegido(v.containsKey('protegido')
        ? {'protegido': v['protegido']}
        : {'protegido': v['comprador_protegido']});
  }
  final cid = ventaHistorialNormalizada(v).clienteId;
  if (cid == null) return false;
  final cli = clientesPorId[cid];
  if (cli == null) return true;
  return clienteEstaProtegido(cli);
}

/// Filtro del historial de ventas (PURO): texto (producto, comprador o
/// vendedor, sin distinguir mayúsculas), producto, moneda y rango de
/// fechas. La moneda ausente cuenta como CUP, igual que en
/// totalesHistorialVentas. No toca visibilidad de protegidos: eso lo
/// siguen resolviendo la tarjeta y los totales.
List<Map<String, dynamic>> filtrarVentasHistorial({
  required List<Map<String, dynamic>> ventas,
  required Map<int, Map<String, dynamic>> productos,
  String texto = '',
  int? productoId,
  String? moneda,
  String? desde,
  String? hasta,
}) {
  final t = texto.trim().toLowerCase();
  return ventas.where((v) {
    if (productoId != null &&
        (v['suplemento_id'] as num?)?.toInt() != productoId) {
      return false;
    }
    // (1.36 H-A2 136-764) la moneda se lee con el lector
    // canónico (ausente = CUP, tolerante): el cast crudo
    // dejaba fuera ventas cuya moneda venía en otro formato.
    if (moneda == 'USD') {
      if (LocalDb.monedaDe(v) != 'USD') return false;
    } else if (moneda == 'CUP') {
      if (LocalDb.monedaDe(v) == 'USD') return false;
    }
    final f = '${v['fecha'] ?? ''}';
    if (f.length >= 10) {
      final dia = f.substring(0, 10);
      if (desde != null && dia.compareTo(desde) < 0) return false;
      if (hasta != null && dia.compareTo(hasta) > 0) return false;
    } else if (desde != null || hasta != null) {
      return false;
    }
    if (t.isNotEmpty) {
      final prodId = (v['suplemento_id'] as num?)?.toInt();
      final nombreProd =
          '${productos[prodId]?['nombre'] ?? 'Producto $prodId'}'
              .toLowerCase();
      final comprador = '${v['comprador_nombre'] ?? ''}'.toLowerCase();
      // Cabo C5: el buscador casa con el VENDEDOR de la
      // venta, no con quien la registró/cobró.
      final vendedor =
          nombreVendedorVentaSuplemento(v).toLowerCase();
      if (!nombreProd.contains(t) &&
          !comprador.contains(t) &&
          !vendedor.contains(t)) {
        return false;
      }
    }
    return true;
  }).toList();
}

class HistorialVentasScreen extends StatefulWidget {
  /// v1.2.1: si es true, filtra solo las ventas del entrenador actual.
  final bool soloMias;

  /// 4/25: venta que resaltar y desplazar a la vista al abrir (llegada
  /// desde el Extracto). Null = comportamiento normal.
  final int? resaltarId;

  const HistorialVentasScreen(
      {super.key, this.soloMias = false, this.resaltarId});

  @override
  State<HistorialVentasScreen> createState() =>
      _HistorialVentasScreenState();
}

class _HistorialVentasScreenState
    extends State<HistorialVentasScreen> {
  // 1.50 A8e-25 (ADJ-150-11, PRIVACIDAD): la restricción
  // «solo mías» se DERIVA DE LA SESIÓN, no del llamador —
  // un entrenador que entre por una vía sin el parámetro
  // (Actividad → «Ver ventas» abría la pantalla sin él) ve
  // SOLO sus ventas; el dueño sigue viendo todo. El
  // parámetro del llamador solo puede AÑADIR restricción.
  bool get _soloMiasEfectivo =>
      widget.soloMias || !AuthService().isOwner;

  List<Map<String, dynamic>> _ventas = [];
  Map<int, Map<String, dynamic>> _productos = {};
  // Rediseño 1.20 (D5): ventas con la anulación aún en cola
  // (la fila sigue en el espejo hasta que el servidor aplica
  // el DELETE); se deriva de ops_queue, sin flags nuevos.
  Set<int> _anuladasPendientes = {};
  // Cliente protegido (2026-10-26, A5): mapa para resolver el
  // candado del comprador en cada fila (el espejo ya lo trae).
  Map<int, Map<String, dynamic>> _clientes = {};
  bool _cargando = true;
  // 1.49 (A8e-27): token de generación de carga — una
  // carga vieja que termina tarde no pisa los datos de la
  // nueva (dos _cargar solapados: refresco + reintento).
  int _genCarga = 0;
  // (136-764) fallo de carga: EstadoError con reintento, no
  // un «Sin ventas registradas» falso.
  String? _errorCarga;
  // 20×20 T5 · m126-01: filas omitidas por ilegibles en
  // la última carga (payloads de la cola o de
  // anulaciones): los totales lo DICEN en vez de
  // presentarse como completos.
  int _omitidasIlegibles = 0;
  // 1.36 H-B3 (136-765): «Mis ventas» sin identidad resuelta
  // (telegramId null) no es «Sin ventas»: es un fallo con
  // nombre y reintento.
  bool _identidadNoResuelta = false;
  // Resaltado (4/25): id + llave por fila para desplazar a la venta.
  int? _resaltado;
  final _llaves = <int, GlobalKey>{};
  // FIN-18 de Argón (1.20): ListView.builder no construye las
  // filas fuera de pantalla; para saltar a una venta lejana se
  // usa el controller con una posición estimada y luego el
  // ensureVisible fino. _posResaltado = índice en la lista de
  // ítems (con encabezados de día) registrado al construir.
  final _scrollCtrl = ScrollController();
  int _posResaltado = -1;
  // Filtros (3/25): texto, producto, moneda y rango de fechas.
  final _textoCtrl = TextEditingController();
  String _texto = '';
  int? _productoId;
  String? _moneda;
  String? _desde;
  String? _hasta;

  @override
  void dispose() {
    _textoCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  // D-10 (1.21): filtrado e ítems agrupados MEMOIZADOS — antes
  // el getter re-filtraba todo en cada acceso (2× por build y
  // por tecla) y _cuerpo re-agrupaba y ESCRIBÍA _posResaltado
  // durante el build. Se recalcula solo al cambiar datos o
  // filtros, vía _refiltrar().
  List<Map<String, dynamic>> _filtradasCache = [];
  List<Object> _itemsCache = [];
  // 1.49 (A8e-08): los TOTALES también se memoizan aquí —
  // _totales() los recalculaba (doble escaneo de la lista
  // filtrada) en CADA build.
  ({double cup, double usd}) _totalesCache = (cup: 0, usd: 0);
  int _nVentasCache = 0;

  List<Map<String, dynamic>> get _ventasFiltradas => _filtradasCache;

  void _refiltrar() {
    _filtradasCache = filtrarVentasHistorial(
      ventas: _ventas,
      productos: _productos,
      texto: _texto,
      productoId: _productoId,
      moneda: _moneda,
      desde: _desde,
      hasta: _hasta,
    );
    _totalesCache = totalesHistorialVentas(_filtradasCache, _clientes,
        esDueno: AuthService().isOwner,
        anuladasPendientes: _anuladasPendientes);
    // L5-4: el conteo «Ventas» sigue la misma regla que los
    // totales (lo anulado no cuenta; lo protegido sí cuenta:
    // el número no revela montos).
    _nVentasCache = _filtradasCache.where((v) {
      final idV = (v['id'] as num?)?.toInt();
      if (idV != null && _anuladasPendientes.contains(idV)) {
        return false;
      }
      return !esVentaAnulada(v);
    }).length;
    final items = <Object>[];
    String? diaActual;
    _posResaltado = -1;
    for (final v in _filtradasCache) {
      final f = '${v['fecha'] ?? ''}';
      final dia = f.length >= 10 ? f.substring(0, 10) : f;
      if (dia != diaActual) {
        diaActual = dia;
        items.add(dia);
      }
      if ((v['id'] as num?)?.toInt() == widget.resaltarId) {
        _posResaltado = items.length;
      }
      items.add(v);
    }
    _itemsCache = items;
  }

  bool get _hayFiltros =>
      _texto.isNotEmpty ||
      _productoId != null ||
      _moneda != null ||
      _desde != null ||
      _hasta != null;

  void _limpiarFiltros() {
    _textoCtrl.clear();
    setState(() {
      _texto = '';
      _productoId = null;
      _moneda = null;
      _desde = null;
      _hasta = null;
      _refiltrar();
    });
  }

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarDatos();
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
    final gen = ++_genCarga;
    // 20×20 T5 · m126-01: contador de omitidas de ESTA
    // carga (vive en todo el método, no en un try).
    var omitidas = 0;
    final todas =
        await LocalDb.instance.allMirror('ventas_suplementos');
    // 1.49 DIN2-4-19 (c): espejo + COLA, como ya hace Servicios.
    // Las ventas offline (op venta_suplemento aún pendiente /
    // enviada / en error) se componen como filas sintéticas
    // marcadas `pendiente_sync`: antes eran invisibles en «Mis
    // ventas» y sus totales hasta sincronizar, con riesgo de
    // que el vendedor repitiera la venta creyendo que no quedó.
    try {
      final uuidsEspejo = <String>{
        for (final v in todas)
          if ('${v['op_uuid'] ?? ''}'.isNotEmpty) '${v['op_uuid']}',
      };
      final ops = await LocalDb.instance.pendingOpsLectura();
      for (final op in ops) {
        if ('${op['tipo']}' != 'venta_suplemento') continue;
        final uuid = '${op['op_uuid'] ?? ''}';
        if (uuid.isNotEmpty && uuidsEspejo.contains(uuid)) continue;
        try {
          final p = jsonDecode('${op['payload']}')
              as Map<String, dynamic>;
          todas.add({
            'op_uuid': uuid,
            'pendiente_sync': 1,
            'suplemento_id': p['suplemento_id'],
            'cantidad': p['cantidad'],
            'precio': p['precio'],
            'precio_oficial': p['precio_oficial'],
            'moneda': p['moneda'],
            'fecha': p['fecha'] ?? op['creada_ts'],
            'comprador_nombre': p['comprador_nombre'],
            'cliente_id': p['cliente_id'],
            'es_fiado': p['es_fiado'],
            'metodo_pago': p['metodo_pago'],
            'vendedor_id': op['telegram_id'],
            'registrado_por': op['telegram_id'],
          });
        } catch (_) {
          // Payload ilegible: no se inventa la fila —
          // pero se CUENTA (m126-01): los totales lo
          // dirán, no se esconde.
          omitidas++;
        }
      }
    } catch (_) {
      // Sin cola legible, el historial es el espejo de siempre.
    }
    // v1.2.1: el entrenador solo ve su propio historial.
    // Fix auditoría Gemini: fallar cerrado — si tid es null, lista vacía.
    final tid = AuthService().telegramId;
    final ventas = _soloMiasEfectivo
        ? (tid != null
            ? todas
                // Cabo C5: «Mis ventas» = las que VENDÍ
                // (vendedor_id ?? registrado_por), no solo
                // las que registré/cobré.
                .where((v) => vendedorVentaSuplementoId(v) == tid)
                .toList()
            : <Map<String, dynamic>>[])
        : todas;
    // 1.50 A8e-13: suplementos y clientes se traen SOLO por
    // los IDs que las ventas visibles referencian (antes se
    // volcaba el espejo entero de ambas tablas en cada
    // carga). La búsqueda sigue recorriendo todas las
    // ventas cargadas y los totales son globales: lo que
    // cambia es solo el coste de componer los mapas de
    // nombres/marcas de las filas que existen.
    final idsProds = <int>{
      for (final v in ventas)
        if ((v['suplemento_id'] as num?)?.toInt() != null)
          (v['suplemento_id'] as num).toInt(),
    };
    final prods = await LocalDb.instance
        .mirrorPorIds('suplementos', idsProds.toList());
    final mapa = <int, Map<String, dynamic>>{};
    for (final p in prods) {
      final id = (p['id'] as num?)?.toInt();
      if (id != null) mapa[id] = p;
    }
    // Cliente protegido (2026-10-26, A5): solo la marca, para el
    // candado de la fila. El entrenador ya ve estos nombres en
    // listas; no se expone nada nuevo.
    final idsClientes = <int>{
      for (final v in ventas)
        if ((v['cliente_id'] as num?)?.toInt() != null)
          (v['cliente_id'] as num).toInt(),
    };
    final todosClientes = await LocalDb.instance
        .mirrorPorIds('clientes', idsClientes.toList());
    final mapaClientes = <int, Map<String, dynamic>>{};
    for (final c in todosClientes) {
      final id = (c['id'] as num?)?.toInt();
      if (id != null) mapaClientes[id] = c;
    }
    ventas.sort((a, b) =>
        '${b['fecha'] ?? ''}'.compareTo('${a['fecha'] ?? ''}'));
    final dbH = await LocalDb.instance.db;
    final opsAnul = await dbH.rawQuery(
        "SELECT payload FROM ops_queue "
        "WHERE tipo = 'anular_venta_suplemento' "
        "AND estado NOT IN ('aplicada', 'rechazada')");
    final anuladas = <int>{};
    for (final r in opsAnul) {
      try {
        final p =
            jsonDecode('${r['payload']}') as Map<String, dynamic>;
        final vid = (p['venta_id'] as num?)?.toInt();
        if (vid != null) anuladas.add(vid);
      } catch (_) {
        // Payload ilegible: no marca nada (la op seguirá su
        // curso en el sync; la marca es solo visual) —
        // pero se cuenta como omitida (m126-01).
        omitidas++;
      }
    }
    if (!mounted || gen != _genCarga) return;
    setState(() {
      _omitidasIlegibles = omitidas;
      _errorCarga = null;
      _identidadNoResuelta = _soloMiasEfectivo && tid == null;
      _ventas = ventas;
      _productos = mapa;
      _anuladasPendientes = anuladas;
      _clientes = mapaClientes;
      _cargando = false;
      // D-17 (1.21): las llaves de resaltado se podan al
      // recargar (crecían con cada venta mostrada).
      _llaves.clear();
      _refiltrar();
    });
    if (widget.resaltarId != null) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _irAResaltado());
    }
  }

  /// Desplaza a la venta resaltada y la tiñe (4/25). Si no está en la
  /// lista (p. ej. otro entrenador con soloMias), no hace nada.
  /// FIN-18 de Argón (1.20): si la fila aún no está construida
  /// (ListView.builder perezoso), salta a su posición estimada
  /// y reintenta el ajuste fino en el siguiente frame.
  void _irAResaltado([int intentos = 0]) {
    final id = widget.resaltarId;
    if (id == null || !mounted) return;
    final ctx = _llaves[id]?.currentContext;
    if (ctx == null) {
      if (intentos < 3 &&
          _posResaltado >= 0 &&
          _scrollCtrl.hasClients) {
        // 1.50 A8e-31: el salto estimado va UNA sola vez y
        // con jumpTo — antes cada reintento relanzaba un
        // animateTo que cancelaba el anterior y la lista
        // vibraba sin llegar; el ajuste fino lo hace
        // ensureVisible cuando la fila ya existe.
        if (intentos == 0) {
          final destino = _posResaltado * 116.0;
          final maximo = _scrollCtrl.position.maxScrollExtent;
          _scrollCtrl.jumpTo(destino > maximo ? maximo : destino);
        }
        WidgetsBinding.instance.addPostFrameCallback(
            (_) => _irAResaltado(intentos + 1));
      }
      return;
    }
    setState(() => _resaltado = id);
    Scrollable.ensureVisible(ctx,
        // 1.35 (UI-13): duración por el token · UI136-07: y
        // por la guarda de «Reducir movimiento».
        duration:
            AppMovimiento.resuelta(context, AppMovimiento.larga),
        alignment: 0.5);
  }

  Future<void> _anular(Map<String, dynamic> v) async {
    // 1.49 DIN2-4-21 (c): la confirmación ya no es genérica —
    // nombra los efectos colaterales de ESTA venta (fiado,
    // promo, inscripción) para que el dueño decida sabiendo
    // qué más debe revisar al anular.
    final avisos = <String>[
      'Se anulará esta venta y se restaurará el stock.',
      if (v['es_fiado'] == 1 || v['es_fiado'] == true)
        'Era una venta FIADA: la deuda del cliente también '
            'deja de existir.',
      if (ventaConPromo(v))
        'Aplicó la promo de 1 mes gratis: revisa la '
            'mensualidad del cliente tras anular.',
      if ((v['via_inscripcion'] as num?)?.toInt() == 1 ||
          v['via_inscripcion'] == true)
        'Vino de una inscripción: revisa también el asiento '
            'de esa inscripción.',
    ];
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Anular venta',
      icono: Icons.undo_rounded,
      peligro: true,
      // 20×20 T3 · m127-06: cada consecuencia en su
      // propia línea — antes se fundían en un solo
      // párrafo con join(' ').
      mensaje: '${avisos.join('\n')} ¿Continuar?',
      aceptar: 'Anular venta',
    );
    if (!ok) return;
    // Autoauditoría 1.22 #2 (D2-10): re-chequeo DENTRO de la
    // función (antes solo el botón se ocultaba): un doble toque
    // o una lista sin refrescar encolaba DOS anulaciones de la
    // misma venta.
    // 1.49 DIN2-4-24 (c) + A8e-33: lectura tolerante del id
    // (patrón D-05 del archivo): un flag/id como bool no
    // revienta la anulación con un cast duro, y un id no
    // numérico aborta con aviso en vez de lanzar un
    // TypeError mudo o salir en silencio.
    final idAnular = (v['id'] as num?)?.toInt() ??
        int.tryParse('${v['id'] ?? ''}');
    if (idAnular == null) {
      mostrarSnack(context,
          'Esta venta no tiene un identificador válido para anularla',
          significado: SignificadoChip.alerta);
      return;
    }
    final encolada = await encolarAnulacionVenta(idAnular);
    if (!mounted) return;
    if (!encolada) {
      mostrarSnack(context,
          'Esta venta ya tiene una anulación pendiente de sincronizar',
          significado: SignificadoChip.alerta);
      _cargar();
      return;
    }
    // ARG136-08: por la vía que consume el error a propósito.
    SyncEngine.instance.pushEnSegundoPlano();
    if (mounted) {
      mostrarSnack(context, 'Venta anulada (se sincronizará)', significado: SignificadoChip.exito);
      _cargar();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron(
        _soloMiasEfectivo ? 'Mis ventas' : 'Ventas de suplementos',
      ),
      body: Column(
        children: [
          // UI136-02: sin SyncBanner propio — el estado de sync
          // se dice una sola vez, en el marco (Regla 6).
          // F2G-10 (121-05): buscador y filtros solo existen
          // cuando hay datos que buscar/filtrar.
          if (!_cargando && _errorCarga == null && _ventas.isNotEmpty)
            _filtros(),
          // 1.38 (DES-TI-02): la tarjeta de totales NO se
          // pinta en cero (regla 4 de la casa): cargando,
          // sin ventas o con el filtro sin resultados, el
          // cuerpo ya lo dice con su EstadoVacio — enseñar
          // «0 CUP · 0 USD · 0 ventas» encima era un
          // reporte en cero ocupando espacio permanente.
          // F2G-09 (121-06): si TODO lo filtrado está anulado no
          // hay totales que pintar (nada de «0 CUP · 0 USD · 0»).
          if (!_cargando &&
              _ventasFiltradas.any((v) =>
                  !esVentaAnulada(v) &&
                  !_anuladasPendientes
                      .contains((v['id'] as num?)?.toInt())))
            _totales(),
          Expanded(child: _cuerpo()),
        ],
      ),
    );
  }

  Widget _totales() {
    // Argón #9 (ALTO): los totales excluían nada y revelaban el
    // monto de ventas protegidas que la tarjeta oculta con candado.
    // A8e-08: se leen de la memo de _refiltrar, no se
    // recalculan por build.
    final cup = _totalesCache.cup;
    final usd = _totalesCache.usd;
    final nVentas = _nVentasCache;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.md, AppEspacio.sm, AppEspacio.md, 0),
      child: Tarjeta(
        padding: const EdgeInsets.all(AppEspacio.md),
        child: Column(
          children: [
            Row(
              mainAxisAlignment:
                  MainAxisAlignment.spaceAround,
              children: [
                _totalCol(
                    'Total CUP', '${cup.toStringAsFixed(0)} CUP'),
                _totalCol('Total USD',
                    '${usd.toStringAsFixed(2)} USD'),
                _totalCol('Ventas', '$nVentas'),
              ],
            ),
            // 20×20 T5 · m126-01: lo omitido se marca —
            // estos totales no son «el historial
            // completo» si hubo filas ilegibles.
            if (_omitidasIlegibles > 0) ...[
              const SizedBox(height: AppEspacio.xs),
              Text(
                '$_omitidasIlegibles fila(s) no se pudieron '
                'leer y no están en estos totales.',
                style: AppTexto.secundario.copyWith(
                    color: AppColores.errorTexto(context)),
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _totalCol(String etiqueta, String valor) {
    return Column(
      children: [
        // UI136-06: cifras tabulares (tnum) en los totales.
        Text(valor,
            style: AppTexto.conTabulares(AppTexto.subtitulo)),
        Text(etiqueta, style: AppTexto.secundario),
      ],
    );
  }

  Widget _cuerpo() {
    if (_cargando) {
      return const EstadoCargando(texto: 'Cargando ventas…');
    }
    // (136-764) fallo de carga con reintento.
    if (_errorCarga != null && _ventas.isEmpty) {
      return EstadoError(
        titulo: 'No se pudo cargar el historial de ventas',
        detalle: _errorCarga,
        onReintentar: () {
          setState(() {
            _errorCarga = null;
            _cargando = true;
          });
          _cargar();
        },
      );
    }
    // 1.36 H-B3 (136-765): sin identidad no hay «Mis ventas»
    // que filtrar — se dice como fallo con reintento, no
    // como un historial vacío sano.
    if (_identidadNoResuelta) {
      return EstadoError(
        titulo: 'No se pudo saber quién eres',
        detalle: 'Tu sesión no resolvió tu identidad; sin '
            'ella no se pueden filtrar tus ventas.',
        onReintentar: () {
          setState(() {
            _identidadNoResuelta = false;
            _cargando = true;
          });
          _cargar();
        },
      );
    }
    if (_ventas.isEmpty) {
      return const EstadoVacio(
        icono: Icons.receipt_long_rounded,
        titulo: 'Sin ventas registradas',
        subtitulo:
            'Las ventas de suplementos aparecerán aquí.',
      );
    }
    final filtradas = _ventasFiltradas;
    if (filtradas.isEmpty) {
      return EstadoVacio(
        icono: Icons.search_off_rounded,
        titulo: 'Sin ventas con esos filtros',
        subtitulo: 'Prueba con otro texto, producto o fecha.',
        textoAccion: _hayFiltros ? 'Limpiar filtros' : null,
        onAccion: _hayFiltros ? _limpiarFiltros : null,
      );
    }
    // V23: la lista se agrupa por día con encabezados claros;
    // cada tarjeta ya lee en tres niveles (producto → total →
    // fecha · vendedor → comprador). La agrupación y la
    // posición del resaltado vienen de la caché de _refiltrar()
    // (D-10: nada de computar ni escribir estado en build).
    final items = _itemsCache;
    return RefrescoIron(
      onRefresh: _cargar,
      child: ListView.builder(
        controller: _scrollCtrl,
        padding: const EdgeInsets.all(AppEspacio.md),
        itemCount: items.length,
        itemBuilder: (ctx, i) {
          final it = items[i];
          if (it is String) {
            return Padding(
              padding: EdgeInsets.only(
                  top: i == 0 ? 0 : AppEspacio.sm,
                  bottom: AppEspacio.sm),
              child: Text(fmtFecha(it), style: AppTexto.subtitulo),
            );
          }
          return _fila(it as Map<String, dynamic>);
        },
      ),
    );
  }

  /// Controles de filtro. 3/25: buscador, producto, moneda y
  /// rango en tres filas permanentes. 1.34 (C-48 · G-02):
  /// PLEGADO — el buscador queda y lo demás vive en la hoja
  /// tras el botón «Filtrar · …» que nombra lo activo (molde
  /// de Actividad). Los totales de arriba ya reflejan lo
  /// filtrado.
  Widget _filtros() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.md, AppEspacio.sm, AppEspacio.md, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: TextField(
            controller: _textoCtrl,
            onChanged: (v) => setState(() {
                          _texto = v;
                          _refiltrar();
                        }),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: 'Buscar producto, cliente o vendedor…',
              suffixIcon: _texto.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded),
                      onPressed: () {
                        _textoCtrl.clear();
                        setState(() {
                          _texto = '';
                          _refiltrar();
                        });
                      },
                    )
                  : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadio.md),
              ),
              contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppEspacio.md),
            ),
            ),
          ),
          const SizedBox(width: AppEspacio.sm),
          Flexible(child: _botonFiltrosVentas()),
        ],
      ),
    );
  }

  String _resumenFiltrosVentas() => resumenFiltrosVentasTxt(
        producto: _productoId == null
            ? null
            : '${_productos[_productoId]?['nombre'] ?? 'Producto'}',
        moneda: _moneda,
        desde: _desde,
        hasta: _hasta,
      );

  Widget _botonFiltrosVentas() {
    return OutlinedButton.icon(
      icon: const Icon(IconosCasa.filtros, size: 16),
      // Yunque 1.34 (C2-5): resumen a 2 líneas (ver Auditoría).
      label: Text(_resumenFiltrosVentas(),
          style: AppTexto.metadato,
          // F2G-10 (121-17): el resumen no se trunca a 2 líneas:
          // nombra TODOS los filtros activos y el rango con días.
          maxLines: 4),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.md, vertical: AppEspacio.sm),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadio.lg),
        ),
      ),
      onPressed: _abrirFiltrosVentas,
    );
  }

  Future<void> _abrirFiltrosVentas() async {
    final productos = _productos.values.toList()
      ..sort((a, b) =>
          '${a['nombre'] ?? ''}'.compareTo('${b['nombre'] ?? ''}'));
    final r = await showModalBottomSheet<
        ({
          int? productoId,
          String? moneda,
          String? desde,
          String? hasta
        })>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(AppRadio.xl)),
      ),
      builder: (ctx) => _HojaFiltrosVentas(
        productos: productos,
        productoId: _productoId,
        moneda: _moneda,
        desde: _desde,
        hasta: _hasta,
      ),
    );
    if (r == null || !mounted) return;
    setState(() {
      _productoId = r.productoId;
      _moneda = r.moneda;
      _desde = r.desde;
      _hasta = r.hasta;
      _refiltrar();
    });
  }


  Widget _fila(Map<String, dynamic> v) {
    // 1.50 A8e-17: la fila lee la venta por el normalizador
    // único (y desaparece el ejemplar muerto que se calculaba
    // sin usarse).
    final nv = ventaHistorialNormalizada(v);
    final prodId = nv.suplementoId;
    final prod = prodId != null ? _productos[prodId] : null;
    final nombreProd =
        '${prod?['nombre'] ?? 'Producto sin nombre'}';
    final precio = nv.precio;
    // 1.49 DIN2-4-23 (c): el chip «precio diferente» compara
    // contra el oficial ASENTADO en la propia venta, no contra
    // el oficial ACTUAL del producto — tras una subida de
    // precio, todas las ventas viejas salían marcadas.
    final oficial = (v['precio_oficial'] as num?)?.toDouble() ??
        (prod?['precio_oficial'] as num?)?.toDouble();
    final difiere = oficial != null &&
        (precio - oficial).abs() > 0.009;
    final cant = nv.cantidad;
    final moneda = nv.moneda;
    final tasa = (v['usd_tasa'] as num?)?.toDouble();
    final total = nv.total;
    final vendedor = nombreVendedorVentaSuplemento(v);
    final comprador = '${v['comprador_nombre'] ?? 'Cliente'}';
    // Cliente protegido (2026-10-26, A5): candado junto al nombre
    // del comprador. Anular ya es solo dueño (v1.2.1), así que no
    // hay botón que ocultar en la fila.
    // (136-764) el DUEÑO no tiene vista protegida: sin pasar
    // esDueno, su propia fila le ocultaba total, recibo y
    // detalle como a un entrenador.
    // P-GES-57: la resolución ya no depende del mapa — si el
    // cliente no está en él, el no-dueño falla cerrado.
    final ventaProtegida = ventaHistorialProtegida(v, _clientes,
        esDueno: AuthService().isOwner);
    final fecha = '${v['fecha'] ?? ''}'.length >= 10
        ? '${v['fecha']}'.substring(0, 10)
        : '${v['fecha'] ?? ''}';
    final conPromo = ventaConPromo(v);
    final viaInscripcion =
        (v['via_inscripcion'] as num?)?.toInt() == 1;
    // v1.2.1: nota opcional de la venta (ej: "apartado").
    final nota = '${v['nota'] ?? ''}'.trim();

    // v1.2.4: misma regla en todas las pantallas (negocio.textoTotalVenta).
    final lineaTotal = '$cant x ${precio.toStringAsFixed(2)} $moneda'
        '${tasa != null && tasa > 0 ? ' · tasa ${tasa.toStringAsFixed(2)}' : ''}'
        ' = ${textoTotalVenta(total, moneda, tasa)}';

    final idVenta = (v['id'] as num?)?.toInt() ?? 0;
    // F2G-09 (121-01): la anulación YA APLICADA también se pinta
    // en la fila (antes solo la pendiente de sincronizar tenía
    // chip y la aplicada se veía normal sin sumar en totales).
    final anuladaAplicada = esVentaAnulada(v);
    // 1.49 (A8e-09): la GlobalKey por fila solo se crea si
    // hay un resaltado que buscar — sin resaltarId, cada
    // fila pagaba una llave (y su entrada en el mapa) que
    // nadie consultaba jamás.
    final llave = widget.resaltarId == null
        ? null
        : _llaves.putIfAbsent(idVenta, () => GlobalKey());
    return Padding(
      key: llave,
      padding:
          const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Tarjeta(
        padding: const EdgeInsets.all(AppEspacio.md),
        color: _resaltado == idVenta
            ? AppColores.naranja.withValues(alpha: 0.15)
            : difiere
                ? AppColores.alerta.withValues(alpha: 0.08)
                : null,
        onTap: viaInscripcion ? () => _detalle(v) : null,
        child: Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,
          children: [
            // SL-X1 (G05-4): la fila desbordaba 110 px a la
            // derecha a 360 dp con nombre largo + 3 chips + 2
            // botones de dueño en la misma Row. El nombre va
            // con ellipsis en la fila del título (solo quedan
            // los botones, de ancho fijo) y los chips bajan a
            // una segunda línea flexible (Wrap): no se quita
            // información, solo se reparte.
            Row(
              children: [
                Expanded(
                  child: Text(nombreProd,
                      style: AppTexto.subtitulo,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
                // 13/25: recibo por WhatsApp (dueño; nunca en
                // ventas protegidas, cuyo total/fecha la lista
                // oculta a propósito).
                if (AuthService().isOwner && !ventaProtegida)
                  IconButton(
                    icon: Icon(Icons.receipt_long_rounded,
                        color: AppColores.textoSecundario(context), size: 20),
                    tooltip: 'Recibo por WhatsApp',
                    onPressed: () => _recibo(v),
                  ),
                // v1.2.1: anular es acción del dueño. Con la
                // anulación ya en cola el botón sobra.
                // 20×20 T3 · m129-01: la destructiva va AL
                // FINAL y con fondo teñido de error — antes
                // era un icono más, adyacente e indistinto
                // del recibo (riesgo de toque equivocado).
                if (AuthService().isOwner &&
                    !anuladaAplicada &&
                    v['pendiente_sync'] != 1 &&
                    !_anuladasPendientes.contains(idVenta))
                  IconButton(
                    icon: const Icon(Icons.undo_rounded,
                        color: AppColores.error, size: 20),
                    tooltip: 'Anular venta',
                    style: IconButton.styleFrom(
                      backgroundColor:
                          AppColores.error.withValues(alpha: 0.12),
                    ),
                    onPressed: () => _anular(v),
                  ),
              ],
            ),
            if (viaInscripcion ||
                (difiere && !ventaProtegida) ||
                ((v['es_fiado'] == 1 || v['es_fiado'] == true) &&
                    !ventaProtegida)) ...[
              const SizedBox(height: 4),
              Wrap(
                spacing: AppEspacio.xs,
                runSpacing: AppEspacio.xs,
                children: [
                  if (viaInscripcion)
                    const ChipEstado.libre(
                        texto: 'Inscripción + venta',
                        color: AppColores.naranja,
                        icono: Icons.person_add_rounded),
                  if (difiere && !ventaProtegida)
                    const ChipEstado.libre(
                        texto: 'Precio diferente',
                        color: AppColores.alerta,
                        icono: Icons.warning_amber_rounded),
                  if ((v['es_fiado'] == 1 || v['es_fiado'] == true) &&
                      !ventaProtegida)
                    const ChipEstado.semantico(
                        texto: 'Fiado',
                        significado: SignificadoChip.alerta),
                ],
              ),
            ],
            if (v['pendiente_sync'] == 1) ...[
              const SizedBox(height: 4),
              const ChipEstado.semantico(
                  texto: 'Pendiente de sincronizar',
                  significado: SignificadoChip.alerta),
            ],
            if (_anuladasPendientes.contains(idVenta)) ...[
              const SizedBox(height: 4),
              const ChipEstado.semantico(
                  texto: 'Anulada · pendiente de sincronizar',
                  significado: SignificadoChip.error),
            ],
            if (anuladaAplicada &&
                !_anuladasPendientes.contains(idVenta)) ...[
              const SizedBox(height: 4),
              const ChipEstado.semantico(
                  texto: 'Anulada',
                  significado: SignificadoChip.error),
            ],
            const SizedBox(height: 4),
            // Cliente protegido (2026-10-26, Protegido 2 residual
            // #9): la tarjeta no muestra fecha ni total de la venta
            // (quedan producto + comprador + candado).
            if (!ventaProtegida)
              Text(
                lineaTotal,
                // UI136-06: cifras tabulares (tnum).
                // F2G-09: en la anulada el total se atenúa y se
                // tacha — no manda como el de una venta viva.
                style: AppTexto.conTabulares(AppTexto.cuerpo.copyWith(
                    fontWeight: FontWeight.w600,
                    color: anuladaAplicada
                        ? AppColores.textoSecundario(context)
                        : null,
                    decoration: anuladaAplicada
                        ? TextDecoration.lineThrough
                        : null)),
              ),
            if (nota.isNotEmpty && !ventaProtegida)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(
                  children: [
                    Icon(Icons.sticky_note_2_rounded,
                        size: 13,
                        color: AppColores.textoSecundario(context)),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        nota,
                        style: AppTexto.secundario.copyWith(
                            fontStyle: FontStyle.italic),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    ventaProtegida
                        ? '$vendedor → $comprador'
                        : '$fecha · $vendedor → $comprador'
                            '${conPromo ? ' · +1 mes gratis' : ''}',
                    style: AppTexto.secundario,
                  ),
                ),
                if (ventaProtegida)
                  const Icon(Icons.lock_rounded,
                      size: 16, color: AppColores.naranja),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 13/25: recibo completo de la venta por WhatsApp (dueño):
  /// producto, cantidad, precio, total, método (si la fila lo
  /// trae; si no, la línea no sale, jamás se inventa), cliente,
  /// vendedor y fecha. El teléfono sale de la ficha si lo hay;
  /// si no, el dueño lo escribe (patrón de ficha.dart).
  Future<void> _recibo(Map<String, dynamic> v) async {
    // 1.50 A8e-17: también por el normalizador único.
    final nv = ventaHistorialNormalizada(v);
    final prodId = nv.suplementoId;
    final prod = prodId != null ? _productos[prodId] : null;
    final precio = nv.precio;
    final cant = nv.cantidad;
    final moneda = nv.moneda;
    final total = nv.total;
    final metodo = '${v['metodo'] ?? ''}'.trim();
    final texto = textoComprobanteCompra(
      nombreProducto: '${prod?['nombre'] ?? 'Producto $prodId'}',
      cantidad: cant,
      precio: precio,
      moneda: moneda,
      total: total,
      nombreComprador: '${v['comprador_nombre'] ?? 'Cliente'}',
      fechaIso: '${v['fecha'] ?? ''}',
      conPromo: ventaConPromo(v),
      // 20×20 T3 · S09 m129-03: el fiado se juzga con el
      // predicado tolerante de la casa (flagTol: también
      // '1'/'true' en texto), no con la comparación cruda
      // que dejaba un fiado marcado en texto como venta
      // pagada en el recibo.
      esFiado: LocalDb.flagTol(v['es_fiado']),
      metodo: metodo.isEmpty ? null : metodo,
      vendedor: nombreVendedorVentaSuplemento(v),
    );
    // m129-03 + m131a-01: el cliente sale del
    // NORMALIZADOR (enteroTolerante) — el cast crudo
    // `as num?` devolvía null con el id en texto y el
    // recibo no precargaba un móvil que la ficha sí
    // conoce.
    final cid = nv.clienteId;
    // 1.32 (D-6, familia teléfono efectivo): el recibo se
    // pre-rellena desde el teléfono EFECTIVO (movil primero),
    // no desde el `telefono` crudo (que en el migrado es el
    // carnet y nacía vacío, o un número viejo).
    final cliHist = cid != null ? _clientes[cid] : null;
    final waNum = cliHist != null ? telefonoEfectivoWa(cliHist) : '';
    // El campo guarda 8 dígitos (como el resto de la app); el 53
    // va solo al armar el wa.me (igual que en ficha.dart).
    if (!mounted) return;
    // 1.29 (Oleada 4, barrido): el diálogo vive en un
    // StatefulWidget dueño de su controlador
    // (_DialogoReciboWa), envío incluido. Antes el
    // controlador se disponía nada más cerrar el diálogo,
    // con la animación de salida aún reconstruyendo el
    // campo (defecto D-B1-08).
    // UI136-04: la tarjeta del comprobante con los MISMOS
    // datos del texto — el reenvío también ofrece la pieza
    // de marca (motor 136-291…293). Fiado y promo salen de
    // la fila con la regla de la casa (TJ-14: el fiado
    // nunca lleva sello PAGADO ni banda de promo).
    final tarjeta = TarjetaWaComprobante(
      cliente: '${v['comprador_nombre'] ?? 'Cliente'}',
      titulo: 'Suplemento',
      producto: '${prod?['nombre'] ?? 'Producto $prodId'}',
      cantidad: cant,
      fechaIso: '${v['fecha'] ?? ''}',
      total: total,
      moneda: moneda,
      esFiado: v['es_fiado'] == 1 || v['es_fiado'] == true,
      conPromo: ventaConPromo(v),
    );
    final accion = await showDialog<String>(
      context: context,
      builder: (_) => _DialogoReciboWa(
        texto: texto,
        telefonoInicial: waNum.length == 10 ? waNum.substring(2) : '',
        tarjeta: tarjeta,
      ),
    );
    if (accion == 'tarjeta' && mounted) {
      await mostrarCompartirTarjetaWa(
        context,
        tarjeta: tarjeta,
        texto: texto,
        nombreArchivo: 'tarjeta_comprobante',
      );
    }
  }

  /// Detalle expandido de una venta con inscripción: dos bloques,
  /// "Cliente" (del espejo local si ya sincronizó) y "Venta".
  Future<void> _detalle(Map<String, dynamic> v) async {
    // 1.49 DIN2-4-22 (c): el detalle aplica el MISMO criterio
    // de protección que la fila y los totales — antes pintaba
    // precio/total sin guarda y el importe protegido se leía
    // abriendo el detalle.
    if (ventaHistorialProtegida(v, _clientes,
        esDueno: AuthService().isOwner)) {
      mostrarSnack(context, 'Venta de un cliente protegido.',
          significado: SignificadoChip.alerta);
      return;
    }
    // D-10 (1.21): el cliente sale del mapa ya cargado en el
    // estado; antes se releía el espejo entero por un id.
    final cid = (v['cliente_id'] as num?)?.toInt();
    final cliente = cid != null ? _clientes[cid] : null;
    final moneda = '${v['moneda'] ?? 'CUP'}';
    final esUsd = moneda == 'USD';
    final tasa = (v['usd_tasa'] as num?)?.toDouble();
    final precio = (v['precio'] as num?)?.toDouble() ?? 0;
    final cant = (v['cantidad'] as num?)?.toInt() ?? 0;
    final total =
        (v['total'] as num?)?.toDouble() ?? precio * cant;
    final prodId = (v['suplemento_id'] as num?)?.toInt();
    final prod = prodId != null ? _productos[prodId] : null;
    final conPromo = ventaConPromo(v);
    if (!mounted) return;

    Widget fila(String e, String valor, {bool destacada = false}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: AppEspacio.xs),
          child: Row(
            crossAxisAlignment:
                CrossAxisAlignment.start,
            children: [
              SizedBox(
                  width: 92,
                  child: Text(e,
                      style: AppTexto.secundario)),
              Expanded(
                  child: Text(valor,
                      // UI136-06: cifras tabulares (tnum).
                      // F2G-10 (121-21): la fila destacada (Total)
                      // pesa más que Cantidad/Precio.
                      style: AppTexto.conTabulares(destacada
                          ? AppTexto.subtitulo
                          : AppTexto.cuerpo))),
            ],
          ),
        );

    await showDialog<void>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Inscripción + venta',
        iconoTitulo: Icons.person_add_rounded,
        contenido: Column(
            crossAxisAlignment:
                CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const EncabezadoSeccion(titulo: 'Cliente'),
              fila('Nombre',
                  '${v['comprador_nombre'] ?? cliente?['nombre'] ?? 'Cliente'}'),
              // Cliente protegido (2026-10-26, A5): el entrenador
              // NO ve teléfono, estado ni vencimiento del comprador
              // protegido; solo el nombre y el candado. El resto de
              // la venta (producto, precio) no es personal.
              if (cliente != null &&
                  esVistaProtegida(cliente,
                      esDueno: AuthService().isOwner))
                const Row(
                  children: [
                    Icon(Icons.lock_rounded,
                        size: 16, color: AppColores.naranja),
                    SizedBox(width: 4),
                    Expanded(
                      child: Text(bannerClienteProtegido,
                          style: AppTexto.secundario),
                    ),
                  ],
                )
              else if (cliente != null) ...[
                fila('Teléfono',
                    '${cliente['telefono'] ?? '—'}'),
                fila('Estado',
                    '${cliente['estado'] ?? '—'}'),
                fila('Vence',
                    '${cliente['pagado_hasta'] ?? '—'}'),
              ] else
                const Text(
                  'El perfil completo aparecerá al sincronizar.',
                  style: AppTexto.secundario,
                ),
              const EncabezadoSeccion(titulo: 'Venta'),
              fila('Producto',
                  '${prod?['nombre'] ?? 'Producto $prodId'}'),
              fila('Cantidad', '$cant'),
              fila('Precio',
                  '${precio.toStringAsFixed(2)} $moneda'),
              if (esUsd && tasa != null)
                fila('Tasa',
                    '${tasa.toStringAsFixed(2)} CUP/USD'),
              fila('Total', textoTotalVenta(total, moneda, tasa),
                  destacada: true),
              fila('Fecha', '${v['fecha'] ?? '—'}'),
              // Yunque 1.34 (C2-3): el detalle no nombraba al
              // vendedor (la fila y el diálogo de anular sí).
              fila('Vendedor', nombreVendedorVentaSuplemento(v)),
              // P-GES-57: el detalle también dice el método,
              // si fue fiado y si su anulación está en camino
              // (antes había que salir a la fila a buscarlo).
              fila('Método',
                  '${v['metodo'] ?? ''}'.trim().isEmpty
                      ? '—'
                      : '${v['metodo']}'),
              if (v['es_fiado'] == 1 || v['es_fiado'] == true)
                fila('Fiado', 'Sí — quedó a deber'),
              if (_anuladasPendientes
                  .contains((v['id'] as num?)?.toInt()))
                fila('Anulación',
                    'Encolada — pendiente de sincronizar'),
              if (conPromo)
                fila('Promo', '1 mes gratis asignado'),
            ],
          ),
        acciones: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }
}

/// 1.29 (Oleada 4, barrido de diálogos): «Recibo por
/// WhatsApp» como StatefulWidget DUEÑO de su controlador,
/// dispuesto en dispose() — el patrón de la casa. El envío
/// (validar el móvil, armar el wa.me y abrirlo) vive dentro,
/// como antes.
class _DialogoReciboWa extends StatefulWidget {
  const _DialogoReciboWa({
    required this.texto,
    required this.telefonoInicial,
    this.tarjeta,
  });

  final String texto;
  final String telefonoInicial;

  /// UI136-04: la tarjeta de marca de esta venta; el diálogo
  /// la ofrece como «Enviar tarjeta» y devuelve 'tarjeta'.
  final Widget? tarjeta;

  @override
  State<_DialogoReciboWa> createState() => _DialogoReciboWaState();
}

class _DialogoReciboWaState extends State<_DialogoReciboWa> {
  late final TextEditingController _telCtrl;

  @override
  void initState() {
    super.initState();
    _telCtrl = TextEditingController(text: widget.telefonoInicial);
  }

  @override
  void dispose() {
    _telCtrl.dispose();
    super.dispose();
  }

  Future<void> _enviar() async {
    final num = normalizarTelefonoWaMe(_telCtrl.text.trim());
    if (num.isEmpty) {
      mostrarSnack(context, 'Escribe un móvil válido',
          significado: SignificadoChip.alerta);
      return;
    }
    final url = Uri.parse(
        'https://wa.me/$num?text=${Uri.encodeComponent(widget.texto)}');
    try {
      // SL-4 · BG-06: un `false` de launchUrl (sin app que
      // abra el enlace) NO lanza: hay que mirarlo o el
      // envío moría sin ningún aviso.
      final abierto =
          await launchUrl(url, mode: LaunchMode.externalApplication);
      if (!abierto) {
        if (mounted) {
          mostrarSnack(context, 'No se pudo abrir WhatsApp',
              significado: SignificadoChip.error);
        }
      } else if (mounted) {
        // 1.36 H-B3 (136-765): al enviar, el diálogo se
        // cierra con su confirmación — antes quedaba abierto
        // sin decir si el recibo salió.
        Navigator.pop(context);
        mostrarSnack(context, 'WhatsApp abierto con el recibo: envíalo en el chat',
            significado: SignificadoChip.exito);
      }
    } catch (_) {
      if (mounted) {
        mostrarSnack(context, 'No se pudo abrir WhatsApp',
            significado: SignificadoChip.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Recibo por WhatsApp',
      iconoTitulo: Icons.receipt_long_rounded,
      contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.texto.replaceAll('*', '')),
            const SizedBox(height: 12),
            TextField(
              controller: _telCtrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Móvil del cliente',
                prefixText: '+53 ',
                hintText: '8 dígitos',
              ),
            ),
          ],
        ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cerrar'),
        ),
        // UI136-04: la pieza de marca, por la hoja de
        // compartir del sistema (wa.me no adjunta imágenes).
        if (widget.tarjeta != null)
          OutlinedButton.icon(
            icon: const Icon(Icons.image_rounded),
            label: const Text('Enviar tarjeta'),
            onPressed: () => Navigator.pop(context, 'tarjeta'),
          ),
        ElevatedButton.icon(
          icon: const Icon(Icons.send_rounded),
          label: const Text('Enviar por WhatsApp'),
          onPressed: _enviar,
        ),
      ],
    );
  }
}

/// 1.34 (C-48 · G-02): resumen compacto del rango de fechas
/// para la etiqueta del botón «Filtrar · …»: «1-30 nov» si
/// ambas fechas caen en el mismo mes; si no, las fechas
/// sueltas con fmtFecha. null si no hay rango.
/// Yunque 2.34 (F-7): resumen del botón de filtros de
/// Ventas con gramática corta — producto truncado,
/// «Todos» en vez de «Todos los productos» y rango sin el
/// año cuando es el año en curso. El peor caso real (los 5
/// botones a la vez) medía ~4 líneas a 360 dp × 1.3 y la
/// cola se elidía pese a las 2 líneas de C2-5.
/// Yunque 3 (K3-5): un grado más — producto a 10 y rango
/// entre años como «dic 25 – ene 26». PURO.
String resumenFiltrosVentasTxt({
  required String? producto,
  required String? moneda,
  required String? desde,
  required String? hasta,
}) {
  final partes = <String>[
    'Filtrar',
    // Yunque 3 (K3-5): el producto se trunca a 10 (antes
    // 14): con el rango entre años ni a escala 1,0 cabía el
    // peor caso en las 2 líneas de 116 dp (medido con
    // TextPainter/Roboto en test/yunque2_resumenes_test).
    producto == null ? 'Todos' : truncarResumen(producto, 10),
  ];
  if (moneda != null) partes.add(moneda);
  final rango = _resumenRangoVentas(desde, hasta);
  if (rango != null) partes.add(rango);
  return partes.join(' · ');
}

String? _resumenRangoVentas(String? desde, String? hasta) {
  if (desde == null && hasta == null) return null;
  const meses = [
    'ene', 'feb', 'mar', 'abr', 'may', 'jun',
    'jul', 'ago', 'sep', 'oct', 'nov', 'dic',
  ];
  final actual = ahoraHabana().year;
  String corta(DateTime f, {required bool conAno}) =>
      '${f.day} ${meses[f.month - 1]}${conAno ? ' ${f.year}' : ''}';
  if (desde != null && hasta != null) {
    final d = DateTime.tryParse(desde);
    final h = DateTime.tryParse(hasta);
    if (d == null || h == null) {
      return '${fmtFecha(desde)} – ${fmtFecha(hasta)}';
    }
    if (d.year == h.year && d.month == h.month) {
      return '${d.day}-${h.day} ${meses[d.month - 1]}'
          '${d.year == actual ? '' : ' ${d.year}'}';
    }
    if (d.year == h.year) {
      // Yunque 2.34 (F-7): el año en curso no se repite.
      return '${corta(d, conAno: false)} – '
          '${corta(h, conAno: d.year != actual)}';
    }
    // Yunque 3 (K3-5): entre años, la forma más corta —
    // meses con años de 2 dígitos y SIN días («dic 25 –
    // ene 26», la forma que sugirió el auditor de K3): con
    // años completos el peor caso (producto largo + USD)
    // medía 4 líneas a 116 dp. Los días exactos quedan en
    // la hoja de filtros; el botón nombra meses y años.
    String corta2(DateTime f) =>
        '${meses[f.month - 1]} '
        '${(f.year % 100).toString().padLeft(2, '0')}';
    return '${corta2(d)} – ${corta2(h)}';
  }
  if (desde != null) {
    final d = DateTime.tryParse(desde);
    return d == null
        ? 'Desde ${fmtFecha(desde)}'
        : 'Desde ${corta(d, conAno: d.year != actual)}';
  }
  final h = DateTime.tryParse(hasta!);
  return h == null
      ? 'Hasta ${fmtFecha(hasta)}'
      : 'Hasta ${corta(h, conAno: h.year != actual)}';
}

/// 1.34 (C-48 · G-02): hoja de filtros del Historial de
/// ventas. Copia temporal: «Aplicar» devuelve el resultado
/// por el Navigator; «Limpiar» restaura la copia a «todo».
class _HojaFiltrosVentas extends StatefulWidget {
  final List<Map<String, dynamic>> productos;
  final int? productoId;
  final String? moneda;
  final String? desde;
  final String? hasta;

  const _HojaFiltrosVentas({
    required this.productos,
    required this.productoId,
    required this.moneda,
    required this.desde,
    required this.hasta,
  });

  @override
  State<_HojaFiltrosVentas> createState() => _HojaFiltrosVentasState();
}

class _HojaFiltrosVentasState extends State<_HojaFiltrosVentas> {
  late int? _productoId = widget.productoId;
  late String? _moneda = widget.moneda;
  late String? _desde = widget.desde;
  late String? _hasta = widget.hasta;

  /// P-GES-57: el producto filtrado ya no está en el
  /// catálogo cargado (eliminado tras filtrar): la hoja lo
  /// detecta, lo restablece y lo DICE — antes el selector
  /// quedaba con un valor fuera de catálogo y la lista en
  /// un callejón sin salida.
  bool _productoFueraDeCatalogo = false;

  @override
  void initState() {
    super.initState();
    if (_productoId != null &&
        !widget.productos
            .any((p) => (p['id'] as num?)?.toInt() == _productoId)) {
      _productoId = null;
      _productoFueraDeCatalogo = true;
    }
  }

  /// 1.36 H-B3 (136-765): rango imposible (desde > hasta).
  bool get _rangoInvalido =>
      _desde != null && _hasta != null && _desde!.compareTo(_hasta!) > 0;

  Future<void> _elegirFecha({required bool esDesde}) async {
    final ahora = ahoraHabana();
    final inicial = esDesde ? _desde : _hasta;
    final elegida = await showDatePicker(
      context: context,
      initialDate: inicial != null
          ? DateTime.tryParse(inicial) ?? ahora
          : ahora,
      firstDate: DateTime(2020),
      lastDate: ahora,
    );
    if (elegida == null) return;
    // P-GES-57: la hoja pudo cerrarse mientras el selector
    // de fechas estaba abierto — no se toca un State muerto.
    if (!mounted) return;
    final iso = '${elegida.year.toString().padLeft(4, '0')}-'
        '${elegida.month.toString().padLeft(2, '0')}-'
        '${elegida.day.toString().padLeft(2, '0')}';
    setState(() {
      if (esDesde) {
        _desde = iso;
      } else {
        _hasta = iso;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // F2G-10 (121-04): esta hoja nace de HojaAccion, como todas
    // las de la casa (asa, cabecera y cerrar únicos) — fuera la
    // cabecera propia y el showModalBottomSheet con otra forma.
    return HojaAccion(
      titulo: 'Filtros',
      icono: IconosCasa.filtros,
      cuerpo: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Producto', style: AppTexto.etiqueta),
            if (_productoFueraDeCatalogo)
              const Padding(
                padding: EdgeInsets.only(bottom: AppEspacio.xs),
                child: ErrorInline(
                    'El producto filtrado ya no está en el catálogo: '
                    'el filtro se restableció a «Todos».'),
              ),
            SelectorIron<int?>(
              valor: _productoId,
              pista: 'Todos los productos',
              tituloPanel: 'Producto',
              opciones: [
                const OpcionSelector<int?>(
                  null,
                  'Todos los productos',
                ),
                for (final p in widget.productos)
                  OpcionSelector<int?>(
                    (p['id'] as num?)?.toInt(),
                    '${p['nombre'] ?? 'Producto'}',
                  ),
              ],
              alCambiar: (v) => setState(() => _productoId = v),
            ),
            const SizedBox(height: AppEspacio.md),
            const Text('Moneda', style: AppTexto.etiqueta),
            const SizedBox(height: AppEspacio.sm),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Ambas'),
                  selected: _moneda == null,
                  onSelected: (_) => setState(() => _moneda = null),
                ),
                ChoiceChip(
                  label: const Text('CUP'),
                  selected: _moneda == 'CUP',
                  onSelected: (_) => setState(() => _moneda = 'CUP'),
                ),
                ChoiceChip(
                  label: const Text('USD'),
                  selected: _moneda == 'USD',
                  onSelected: (_) => setState(() => _moneda = 'USD'),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.md),
            const Text('Fechas', style: AppTexto.etiqueta),
            const SizedBox(height: AppEspacio.sm),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon:
                        const Icon(Icons.calendar_today_rounded, size: 16),
                    label: Text(
                        _desde == null
                            ? 'Desde…'
                            : 'Desde ${fmtFecha(_desde)}'),
                    onPressed: () => _elegirFecha(esDesde: true),
                  ),
                ),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    icon:
                        const Icon(Icons.calendar_today_rounded, size: 16),
                    label: Text(
                        _hasta == null
                            ? 'Hasta…'
                            : 'Hasta ${fmtFecha(_hasta)}'),
                    onPressed: () => _elegirFecha(esDesde: false),
                  ),
                ),
              ],
            ),
            if (_desde != null || _hasta != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => setState(() {
                    _desde = null;
                    _hasta = null;
                  }),
                  child: const Text('Limpiar fechas'),
                ),
              ),
            // 1.36 H-B3 (136-765): un rango imposible
            // (desde posterior a hasta) se valida EN la hoja
            // y bloquea Aplicar — antes la lista quedaba
            // vacía sin explicación.
            if (_rangoInvalido)
              const Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                // P-GES-57: el error de la hoja va con el
                // ErrorInline de la casa.
                child: ErrorInline(
                    'La fecha «desde» es posterior a «hasta»: '
                    'ese rango no puede dar ventas.'),
              ),
            const SizedBox(height: AppEspacio.md),
            Row(
              children: [
                TextButton(
                  onPressed: () => setState(() {
                    _productoId = null;
                    _moneda = null;
                    _desde = null;
                    _hasta = null;
                  }),
                  child: const Text('Restablecer'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: _rangoInvalido
                      ? null
                      : () => Navigator.of(context).pop((
                            productoId: _productoId,
                            moneda: _moneda,
                            desde: _desde,
                            hasta: _hasta,
                          )),
                  child: const Text('Aplicar'),
                ),
              ],
            ),
          ],
      ),
    );
  }
}
