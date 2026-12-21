import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../auth.dart';
import '../bloque3.dart';
import '../estadisticas_servicios.dart';
import '../etiqueta_producto.dart';
import '../localdb.dart';
import '../negocio.dart'
    show
        edadDeCarnet,
        fmtMonto,
        kUmbralStockPomosAgua,
        parsearMontoTeclado;
import '../permisos_entrenador.dart';
import '../servicios.dart';
import '../sync.dart';
import '../tiempo.dart';
import '../cliente_banco.dart';
import '../cliente_protegido.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'iconos_propios.dart';
import 'aviso_duplicado.dart';
import 'diseno.dart';
import 'hoja_accion.dart';
import 'primitivas.dart';
import 'servicios_detalle.dart';
import 'foto_resuelta.dart';
import 'skeleton.dart';
import 'ranking_servicios.dart';
import 'servicios_admin.dart';
import 'servicios_estadisticas.dart';
import 'servicios_historial.dart';
import '../errores_sync.dart';
import '../app_log.dart';
import 'permisos_ui.dart';

/// 1.23 (Delta Argón 4ª#6): un solo RegExp reutilizado en el
/// buscador de clientes — antes se construía uno nuevo por
/// cliente en cada filtrado.
final _reNoDigitosServicios = RegExp(r'[^0-9]');

/// v1.8.0: Servicios por dosis — pantalla de venta y cuadre.
///
/// El entrenador vende desde SU pomo; el dueño además gestiona
/// pomos/agua/precios (Administración) y ve las estadísticas. La
/// lógica vive en lib/servicios.dart; aquí solo se presenta y se
/// captura la intención.
/// Resumen de la franja «Hoy» de Vender, puro para test:
/// dosis netas, efectivo neto y ventas por sincronizar.
/// Yunque 4 (L2-4): el conteo de dosis netea con el signo
/// del reverso (cantidad negativa), como ya netea el
/// dinero desde K6-2 y como cuenta el cuadre de esta
/// misma pantalla — antes el reverso se excluía del
/// conteo y la pareja venta+reverso dejaba «1 dosis ·
/// 0 CUP».
(int, double, int) resumenFranjaDelDia(
    List<Map<String, dynamic>> ventasHoy) {
  var dosis = 0;
  var efectivo = 0.0;
  var porSincronizar = 0;
  for (final v in ventasHoy) {
    final cant = (v['cantidad'] as num?)?.toInt() ?? 0;
    final monto =
        ((v['precio_unitario'] as num?)?.toDouble() ?? 0) * cant;
    if ('${v['tipo']}' != 'agua_suelta') {
      dosis += cant;
    }
    if ('${v['metodo']}' == 'efectivo') {
      efectivo += monto;
    }
    if (v['en_cola'] == true) porSincronizar++;
  }
  return (dosis, efectivo, porSincronizar);
}

/// 1.39 (Argón M3A-07a): las ventas que la franja «Hoy» puede
/// RESUMIR para quien mira: el dueño lo ve todo; el
/// entrenador pierde las filas de clientes protegidos (su
/// importe no puede fugarse por el total agregado de la
/// franja — la lista ya las blindaba con X4-04, el resumen
/// no). PURO.
List<Map<String, dynamic>> ventasParaFranjaDelDia(
  List<Map<String, dynamic>> ventas, {
  required bool esDueno,
  required Set<int> protegidosIds,
}) {
  if (esDueno) return ventas;
  return [
    for (final v in ventas)
      if (!protegidosIds
          .contains(parseIdClienteServicio(v['cliente_id'])))
        v,
  ];
}

/// 1.39 (Argón M3A-04): la comisión que la confirmación de
/// la venta MÚLTIPLE enseña — la misma regla A5 del
/// payload: 0 si el dueño vende lo suyo o si es Casa; la
/// base en el resto. Antes la múltiple ni pasaba
/// comisionUnitaria al confirmar y el diálogo pintaba 0
/// mientras el payload aplicaba el default de 50. PURO.
double comisionMostradaVentaMultiple({
  required bool esDueno,
  required int? vendedorSel,
  required int? miTid,
  required bool esCasa,
  required double comisionBase,
}) {
  if (esCasa) return 0;
  if (esDueno && vendedorSel == miTid) return 0;
  return comisionBase;
}

/// 1.39 (Argón M3A-10b): reconcilia la selección de pomo
/// con la lista viva: conserva la elegida si sigue activa;
/// si no (o si aún no hay), el dueño cae a su principal y
/// el resto al primero; null sin pomos. Antes la selección
/// solo se fijaba la primera vez y un pomo desactivado
/// seguía siendo el de venta con el selector pintando otro.
/// PURO.
int? pomoSeleccionadoEntre(
  List<Map<String, dynamic>> pomos,
  int? seleccion, {
  required bool esDueno,
}) {
  // P-GES-52: solo un pomo ACTIVO puede quedar seleccionado.
  // La fila sin la clave `activo` se trata como activa
  // (compatibilidad con fotos viejas); con la clave presente
  // manda su valor, como en el resto del módulo.
  bool activo(Map<String, dynamic> p) =>
      !p.containsKey('activo') ||
      (p['activo'] as num?)?.toInt() == 1;
  final activos = [for (final p in pomos) if (activo(p)) p];
  if (activos.isEmpty) return null;
  int? idDe(Map<String, dynamic> p) => (p['id'] as num?)?.toInt();
  if (seleccion != null && activos.any((p) => idDe(p) == seleccion)) {
    return seleccion;
  }
  if (esDueno) {
    for (final p in activos) {
      if ((p['es_principal'] as num?)?.toInt() == 1) return idDe(p);
    }
  }
  return idDe(activos.first);
}

/// P-GES-52: etiqueta del efectivo del cuadre según de quién
/// es el dinero en pantalla (matriz rol × alcance). El dueño
/// mirando SU vista («Mía») ve su propia caja — su efectivo
/// nunca es «a entregar» (CAMPO-15: lo que el dueño recoge de
/// su caja no genera pendiente); en la vista del gym es el
/// efectivo del gym; el entrenador ve el que debe entregar.
/// PURO.
String etiquetaEfectivoCuadre({
  required bool esDueno,
  required bool vistaGym,
}) {
  if (!esDueno) return 'Efectivo a entregar';
  if (vistaGym) return 'Efectivo del gym';
  return 'Efectivo en mi caja';
}

/// Fila «rótulo + selector» de los diálogos de venta
/// («A nombre de:», «Efectivo lo entrega:»).
///
/// Corrección ronda 3 (Neon, gestion-tipo-sis): la cesión
/// ADJ-SISG-06 envolvió el rótulo en Flexible(flex: 1,
/// loose) junto al Expanded(flex: 1) del selector, y
/// RenderFlex reparte el espacio libre POR FACTOR antes
/// de medir: el selector quedaba condenado al 50 % de la
/// fila para siempre y el sobrante del rótulo quedaba
/// vacío a la derecha. Aquí el rótulo toma su ancho
/// NATURAL con un tope del 45 % de la fila (con elipsis
/// si la escala lo exige, contrato B-4) y el selector se
/// queda con todo el resto, como antes de la cesión.
// 1.49 (A8b-07): caché de anchos naturales de rótulo.
final _cacheAnchoRotulo = <String, double>{};

class _FilaRotuloSelector extends StatelessWidget {
  final String rotulo;
  final Widget selector;

  const _FilaRotuloSelector(
      {required this.rotulo, required this.selector});

  @override
  Widget build(BuildContext context) {
    // INT-CORR-G: SIN LayoutBuilder. Dentro de un
    // DialogoApp (AlertDialog con scroll), el diálogo
    // pide las dimensiones intrínsecas del contenido al
    // dimensionarse y un LayoutBuilder no puede
    // responderlas («LayoutBuilder does not support
    // returning intrinsic dimensions», 9 excepciones en
    // argon_m3a M3A-03c al integrar; en la base la fila
    // era Flexible+Expanded y el diálogo no explotaba).
    // Tampoco sirve repartir por factores (Flexible
    // loose 45 + Expanded 55): medido en
    // corr_r3_servicios_selectores, el sobrante del
    // rótulo NO se redistribuye y la fila no se llena.
    // La geometría de F-S1 se reproduce midiendo el
    // rótulo con TextPainter: toma su ancho natural,
    // capado al 45 % del ancho del contenido. Ese ancho
    // se estima con las constantes del marco real del
    // diálogo (AlertDialog: inset horizontal 80 +
    // padding de contenido 48; DialogoApp capa el
    // contenido a 560): la estimación SOLO gobierna el
    // tope — el selector, en Expanded dentro del Row
    // real, recibe siempre el resto exacto de la fila.
    final estilo = DefaultTextStyle.of(context).style;
    final escalador = MediaQuery.textScalerOf(context);
    // 1.49 (A8b-07): el ancho natural del rótulo se MEMOIZA
    // por (texto, estilo, escala, dirección) — antes cada
    // build creaba y medía un TextPainter nuevo para los
    // mismos rótulos de siempre («A nombre de:», «Efectivo
    // lo entrega:»…). La medición sigue siendo la misma.
    final claveMedida =
        '$rotulo|${estilo.fontFamily}|${estilo.fontSize}|'
        '${estilo.fontWeight}|${escalador.scale(10)}|'
        '${Directionality.of(context)}';
    var anchoNatural = _cacheAnchoRotulo[claveMedida];
    if (anchoNatural == null) {
      final pintor = TextPainter(
        text: TextSpan(text: rotulo, style: estilo),
        textScaler: escalador,
        maxLines: 1,
        textDirection: Directionality.of(context),
      )..layout();
      anchoNatural = pintor.width;
      // G-INT-17: el TextPainter es desechable tras medir —
      // sin dispose() fuga su párrafo nativo en cada build
      // de la fila.
      pintor.dispose();
      if (_cacheAnchoRotulo.length >= 64) _cacheAnchoRotulo.clear();
      _cacheAnchoRotulo[claveMedida] = anchoNatural;
    }
    final anchoContenido = MediaQuery.sizeOf(context).width - 128;
    final referencia = anchoContenido < 560 ? anchoContenido : 560.0;
    final tope = referencia > 0 ? referencia * 0.45 : anchoNatural;
    final anchoRotulo = anchoNatural < tope ? anchoNatural : tope;
    return Row(
      children: [
        SizedBox(
          width: anchoRotulo,
          child: Text(rotulo,
              maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        const SizedBox(width: 8),
        Expanded(child: selector),
      ],
    );
  }
}

class ServiciosScreen extends StatefulWidget {
  /// Ítem 5 (post-1.8.0): el speed dial de Home abre la pantalla ya
  /// posicionada en un tipo de venta ('dosis_sin_agua' |
  /// 'dosis_con_agua' | 'agua_suelta') y el formulario se abre solo.
  final String? tipoInicial;

  /// 1.30 (Oleada 10, FICHA-01): cliente ya elegido al
  /// entrar (desde su ficha): el diálogo de venta nace
  /// con él puesto, sin re-buscarlo. La fila es la del
  /// espejo de clientes (id, nombre, cuenta_casa…).
  final Map<String, dynamic>? clientePreseleccionado;

  /// 1.32 «Mostrador Táctico»: embebida = vista del Pilar 3
  /// (Tienda) — el hub se ENVUELVE sin reconstruirlo
  /// (Addendum 98): mismas zonas, misma lógica, sin su AppBar.
  final bool embebida;

  const ServiciosScreen(
      {super.key,
      this.tipoInicial,
      this.clientePreseleccionado,
      this.embebida = false});

  @override
  State<ServiciosScreen> createState() => _ServiciosScreenState();
}

class _ServiciosScreenState extends State<ServiciosScreen> {
  @override
  void dispose() {
    // 1.23: la barra Deshacer muere con su pantalla.
    _ctrlDeshacer?.close();
    super.dispose();
  }

  bool _cargando = true;
  bool _actualizando = false;
  // 1.50 A8a-15: ops de la cola con payload ilegible en la
  // última carga — quedan fuera de todos los totales y se
  // avisan en la pantalla, no se inventan.
  int _opsIlegibles = 0;
  bool _esDueno = false;
  ({double sinAgua, double conAgua, double agua, double comision})?
      _precios;
  Map<String, dynamic> _ajustes = const {};
  bool _dialogoInicialAbierto = false;
  ({int saldo, double cpp}) _agua = (saldo: 0, cpp: 0);
  List<Map<String, dynamic>> _misPomos = [];
  // 1.25 T95: suplemento por id para la foto del pomo.
  Map<int, Map<String, dynamic>> _supPorId = {};
  int? _pomoSel;
  Map<String, dynamic> _cuadre = const {};
  // 9/25: cuadre del gym (solo dueño) + vista seleccionada.
  Map<String, dynamic> _cuadreGym = const {};
  var _vistaCuadre = 'mia';
  List<Map<String, dynamic>> _ventasHoy = [];
  Set<int> _reversadas = {};
  // X4-04 (Y4): ids de clientes protegidos entre las ventas
  // de hoy, solo para la vista del no-dueño (el dueño ve
  // todo): sus filas salen enmascaradas en _filaVenta.
  Set<int> _protegidosVentasIds = {};
  // 10/25: desglose del pomo seleccionado (dueño), traído por pomo
  // en vez del espejo completo.
  List<Map<String, dynamic>> _desgloseVentas = [];
  List<Map<String, dynamic>> _desgloseSalidas = [];
  List<Map<String, dynamic>> _desgloseOps = [];
  int? _desglosePomoId;
  // 1.49 (A8b-02): memo del desglose calculado — desglosePomo
  // pasea las listas COMPLETAS del pomo y el build lo pedía
  // dos veces por pasada (_haySalidasQueContar y el pie de la
  // tarjeta), con coste sin techo al crecer el historial del
  // pomo. La memo vale mientras pomo y listas sean LOS MISMOS
  // objetos: _cargarDesglose/_cargar los sustituyen enteros,
  // nunca los mutan, así que la identidad basta de clave.
  ({int asignadas, int repartidas, int ventas, int salidas, int saldo})?
      _desgloseMemo;
  Map<String, dynamic>? _desgloseMemoPomo;
  List<Map<String, dynamic>>? _desgloseMemoVentas;
  List<Map<String, dynamic>>? _desgloseMemoSalidas;
  List<Map<String, dynamic>>? _desgloseMemoOps;

  /// 1.49 (A8b-02): el desglose del pomo, calculado una sola
  /// vez por (pomo, listas) y reutilizado dentro del build.
  ({int asignadas, int repartidas, int ventas, int salidas, int saldo})
      _desgloseDe(Map<String, dynamic> pomo) {
    if (_desgloseMemo != null &&
        identical(_desgloseMemoPomo, pomo) &&
        identical(_desgloseMemoVentas, _desgloseVentas) &&
        identical(_desgloseMemoSalidas, _desgloseSalidas) &&
        identical(_desgloseMemoOps, _desgloseOps)) {
      return _desgloseMemo!;
    }
    final d = desglosePomo(
      pomo: pomo,
      ventasEspejo: _desgloseVentas,
      salidasEspejo: _desgloseSalidas,
      opsPendientes: _desgloseOps,
    );
    _desgloseMemo = d;
    _desgloseMemoPomo = pomo;
    _desgloseMemoVentas = _desgloseVentas;
    _desgloseMemoSalidas = _desgloseSalidas;
    _desgloseMemoOps = _desgloseOps;
    return d;
  }
  Map<int, String> _personas = {};
  int? _miTid;
  // 1.36 H-B3 (136-726): caché del padrón para elegir cliente
  // (antes cada venta releía y ordenaba TODO el espejo sin
  // indicador; la caché se invalida en cada _cargar).
  List<Map<String, dynamic>>? _clientesCache;
  // 1.29 (Oleada 4, FB-09): estado de MI petición de relleno
  // para el suplemento del pomo seleccionado (espejo u op aún
  // en cola). Con petición viva, la banda de pomo bajo enseña
  // «ya pediste» en vez del botón.
  bool _rellenoPedidoSel = false;
  bool _pidiendoRelleno = false;
  // 1.28 (M3-C4): autonomía del pomo seleccionado (solo se
  // calcula para el dueño, en _cargarDesglose).
  int? _autonomiaSelDias;
  String? _nivelSel;

  // 1.31 (Mejoras · hub): la pantalla es un hub de zonas —
  // Vender · Día · Inventario · Análisis (+ Precios como
  // pantalla desde Inventario). La zona y la vista de Día
  // viven aquí; cada zona monta lo que ya existía.
  int _zona = 0; // 0 Vender · 1 Día · 2 Inventario · 3 Análisis
  int _diaVista = 0; // 0 Hoy · 1 Historial

  /// Zonas visibles según el rol: Inventario y Estadísticas
  /// solo dueño; Análisis entra también si el entrenador
  /// tiene el permiso de Ranking (la zona le enseña solo
  /// esa tarjeta).
  List<({int id, String nombre})> get _zonasVisibles => [
        (id: 0, nombre: 'Vender'),
        (id: 1, nombre: 'Día'),
        if (_esDueno) (id: 2, nombre: 'Inventario'),
        if (_esDueno || PermisosEntrenador().canVerRankingServicios)
          (id: 3, nombre: 'Análisis'),
      ];

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  // 1.28 (M3-A9): red de error de la carga. Cualquier fallo
  // leyendo ajustes/espejos (un precio con un tipo inesperado
  // era el caso cazado: TypeError y la pantalla se quedaba en
  // «Cargando…» PARA SIEMPRE, sin salida) apaga el spinner y
  // ofrece el error con Reintentar, en vez de un colgado
  // silencioso.
  bool _errorCarga = false;

  // 1.50 A8b-16: tokens monotónicos de generación — una
  // carga vieja que termina la última NO pisa saldos/cuadre
  // más nuevos (ni el desglose del mismo pomo).
  int _genCarga = 0;
  int _genDesglose = 0;

  Future<void> _cargar() async {
    // 1.36 H-B3 (136-726): cada recarga invalida la caché
    // del padrón de _elegirCliente.
    _clientesCache = null;
    final gen = ++_genCarga;
    try {
      await _cargarInterno(gen);
    } catch (e) {
      // 1.50 A8b-18: el fallo de carga queda en bitácora
      // (antes se tragaba sin registro).
      AppLog.error('servicios', 'carga_fallo', d: '$e');
      // 1.50 A8b-16: el fallo de una carga ya superada no
      // marca error sobre la foto nueva.
      if (mounted && gen == _genCarga) {
        setState(() {
          _cargando = false;
          _errorCarga = true;
        });
      }
    }
  }

  Future<void> _cargarInterno(int gen) async {
    final auth = AuthService();
    final tid = auth.telegramId;
    final hoy = hoyHabanaIso();
    // 1.49 (A8b-01): las lecturas independientes de la
    // cabecera (precios, ajustes, agua, meta de personas y
    // pomos) corren EN PARALELO — antes se encadenaban en
    // serie y la pantalla pagaba la suma de todas.
    final cabecera = await Future.wait<Object?>([
      preciosServicios(),
      LocalDb.instance.getAjustes(),
      stockAguaLocal(),
      personasDesdeMetaUsuariosApk(),
      pomosActivosLocal(titularId: auth.isOwner ? null : tid),
    ]);
    final precios = cabecera[0] as ({
      double sinAgua,
      double conAgua,
      double agua,
      double comision
    });
    final ajustes = cabecera[1] as Map<String, dynamic>;
    final agua = cabecera[2] as ({int saldo, double cpp});
    // 10/25 (rendimiento): el directorio de entrenadores ya NO se
    // arma escaneando `pagos` y `ventas_suplementos` completos.
    // Fuente principal: la meta usuarios_apk (la lista mantenida
    // de usuarios de la app). Los titulares de pomo que no estén
    // en la meta se resuelven abajo con una consulta indexada.
    final personas = <int, String>{};
    if (tid != null) {
      personas[tid] = auth.isOwner ? 'Yo (dueño)' : 'Yo';
    }
    // 1.49 (A8b-09): el parseo de la meta vive en
    // personasDesdeMetaUsuariosApk (compartido con Admin);
    // la siembra «Yo…» manda (putIfAbsent, como antes).
    (cabecera[3] as Map<int, String>)
        .forEach((k, v) => personas.putIfAbsent(k, () => v));
    // Ítem 8: el dueño ve TODOS los pomos activos (vende del
    // principal; puede elegir otro); el entrenador solo el suyo.
    final pomos = cabecera[4] as List<Map<String, dynamic>>;
    // Nombre del producto en cada pomo: pomo → suplemento directo.
    // Ítem 13: etiqueta compuesta «Nombre · Categoría».
    final cats = mapaCategoriasSuplemento(
        await LocalDb.instance.allMirror('categorias_suplemento'),
        // 1.36 H-B3 (136-760): en selectores, la categoría
        // inactiva se marca como tal.
        marcarInactivas: true);
    // 10/25: solo los suplementos de los pomos visibles, por PK,
    // en vez del catálogo completo.
    final supIds = <int>{
      for (final l in pomos)
        if (enteroToleranteONullServicio(l['suplemento_id']) != null)
          enteroToleranteServicio(l['suplemento_id']),
    };
    final filasSup = await LocalDb.instance
        .mirrorPorIds('suplementos', supIds.toList());
    final nombreSup = <int, String>{
      for (final s in filasSup)
        if (enteroToleranteONullServicio(s['id']) != null)
          enteroToleranteServicio(s['id']): etiquetaDeSuplemento(s, cats),
    };
    // 1.25 T95: la fila del suplemento de cada pomo,
    // para la foto de la tarjeta (solo presentación).
    _supPorId = {
      for (final s in filasSup)
        if (enteroToleranteONullServicio(s['id']) != null) enteroToleranteServicio(s['id']): s,
    };
    // 10/25: titulares sin nombre en la meta → consulta indexada
    // por telegram_id (sin escanear `pagos`).
    final titularesSinNombre = <int>{};
    for (final l in pomos) {
      final rt = LocalDb.normalizarTelegramId(l['titular_telegram_id']);
      if (rt != null && !personas.containsKey(rt)) {
        titularesSinNombre.add(rt);
      }
    }
    personas.addAll(await LocalDb.instance
        .nombresPorTelegramIds(titularesSinNombre));
    for (final l in pomos) {
      l['producto_nombre'] =
          nombreSup[(l['suplemento_id'] as num?)?.toInt()] ?? 'Servicio';
      final respTid =
          LocalDb.normalizarTelegramId(l['titular_telegram_id']);
      l['titular_nombre'] =
          respTid == null ? '—' : (personas[respTid] ?? 'Entrenador');
      l['titular_tid'] = respTid;
    }
    final misPomosIds = <int>{
      for (final l in pomos)
        if (enteroToleranteONullServicio(l['id']) != null) enteroToleranteServicio(l['id']),
    };
    // 10/25: la pantalla principal ya NO trae el espejo completo
    // de ventas ni el de salidas. Solo las ventas de hoy (vía
    // mirrorPorFecha + índice); el historial completo lo carga la
    // propia pantalla de Historial al abrirse, y el desglose del
    // pomo se trae por pomo al seleccionarlo.
    // Historial (pedido Jc 2026-10-28): el mismo predicado de rol
    // que «Ventas de hoy», sin el filtro de fecha. Las salidas sin
    // venta solo las registra el dueño, así que al entrenador no
    // le llega ninguna.
    bool visibleParaMi(Map<String, dynamic> v) {
      if (auth.isOwner) return true;
      // Ítem 8 (trazabilidad): el entrenador ve las ventas donde es
      // el VENDEDOR y las hechas de SU pomo (p. ej. por el dueño).
      // Las ventas viejas de la época de lotes (pomo_id NULL) solo
      // le llegan por la vía del vendedor.
      final vend = LocalDb.normalizarTelegramId(v['vendedor_id']) ??
          LocalDb.normalizarTelegramId(v['registrado_por']);
      return vend == tid ||
          misPomosIds.contains((v['pomo_id'] as num?)?.toInt());
    }

    final ventasHoyEspejo = await LocalDb.instance
        .mirrorPorFecha('servicio_ventas', 'fecha', hoy, hoy);
    // Reversos de hoy: bastan para marcar «Reversada» en las filas
    // de hoy (un reverso siempre lleva la fecha del día en que se
    // revierte, nunca anterior a su venta).
    final reversadas = <int>{
      for (final v in ventasHoyEspejo)
        if (enteroToleranteONullServicio(v['reverso_de']) != null)
          enteroToleranteServicio(v['reverso_de']),
      // Argón Servicios #6: también las reversiones aún en la
      // cola (sin espejar): el botón de revertir se oculta en
      // cuanto se encola, no cuando sincroniza.
      ...await reversosPendientesVentaIds(),
    };
    final deHoy = ventasHoyEspejo.where(visibleParaMi).toList()
      ..sort((a, b) =>
          ((b['id'] as num?)?.toInt() ?? 0)
              .compareTo((a['id'] as num?)?.toInt() ?? 0));
    // 1.28 (M3-C5): la cola de Servicios de hoy compone
    // la pantalla: las VENTAS aún sin espejar entran en la
    // lista con su marca «en cola» (hasta hoy una venta
    // offline no tenía fila: ni se veía ni se podía revisar).
    final opsCola = await opsPendientesServicios();
    // 1.50 A8a-15: conteo de ilegibles para el aviso.
    final opsIlegibles = contarOpsIlegiblesServicios(opsCola);
    final uuidsEspejo = <String>{
      for (final v in ventasHoyEspejo)
        if ('${v['op_uuid'] ?? ''}'.trim().isNotEmpty)
          '${v['op_uuid']}'.trim(),
    };
    final idsClientesCola = <int>{};
    for (final op in opsCola) {
      if ('${op['tipo']}' != 'venta_servicio') continue;
      try {
        final p = jsonDecode(op['payload'] as String);
        if (p is Map) {
          final cid = (p['cliente_id'] as num?)?.toInt();
          if (cid != null) idsClientesCola.add(cid);
        }
      } catch (_) {}
    }
    final nombresCliente = <int, String>{};
    if (idsClientesCola.isNotEmpty) {
      for (final c in await LocalDb.instance
          .mirrorPorIds('clientes', idsClientesCola.toList())) {
        final cid = (c['id'] as num?)?.toInt();
        if (cid != null) {
          nombresCliente[cid] = '${c['nombre'] ?? 'Sin identificar'}';
        }
      }
    }
    final enCola = ventasHoyDesdeCola(
      ops: opsCola,
      uuidsEspejo: uuidsEspejo,
      fechaIso: hoy,
      nombresCliente: nombresCliente,
      personas: personas,
      // 1.39 (Argón M3A-07b): autor de respaldo de las ops
      // sin telegram_id sellado = el usuario de este
      // dispositivo (paridad S-4).
      tidSesion: tid,
    ).where(visibleParaMi).toList();
    // Las de la cola van primero: son las más recientes.
    final ventasHoy = [...enCola, ...deHoy];
    // X4-04 (Y4): blindaje de protegidos en «Ventas de hoy»
    // — ids protegidos entre los clientes de las ventas
    // visibles, solo si quien mira NO es el dueño (p. ej. el
    // dueño vendió desde el pomo del entrenador a un
    // protegido: la fila es visible por el pomo, pero su
    // nombre e importe no).
    var protegidosVentasIds = const <int>{};
    if (!auth.isOwner) {
      final idsClientesVentas = <int>{
        for (final v in ventasHoy)
          if (parseIdClienteServicio(v['cliente_id']) != null)
            parseIdClienteServicio(v['cliente_id'])!,
      };
      if (idsClientesVentas.isNotEmpty) {
        final filasClientes = await LocalDb.instance
            .mirrorPorIds('clientes', idsClientesVentas.toList());
        final devueltos = <int>{
          for (final c in filasClientes)
            if ((c['id'] as num?)?.toInt() != null)
              enteroToleranteServicio(c['id']),
        };
        protegidosVentasIds = <int>{
          for (final c in filasClientes)
            if (clienteEstaProtegido(c) &&
                (c['id'] as num?)?.toInt() != null)
              enteroToleranteServicio(c['id']),
          // 1.49 DIN2-4-12 (c): el cliente que el espejo NO
          // devuelve entra como protegido (falla CERRADA, el
          // criterio de P-GES-57): antes el ausente no entraba
          // en el set y su importe se fugaba en «Ventas de hoy».
          ...idsClientesVentas.difference(devueltos),
        };
      }
    }
    // 20×20 T2 · m056a-01: cuadre propio y cuadre del
    // gym se esperan EN PARALELO (Future.wait), no en
    // serie: son lecturas independientes y la carga no
    // apaga _cargando hasta tener ambas.
    final cuadres = await Future.wait([
      tid == null
          ? Future<Map<String, dynamic>>.value(
              const <String, dynamic>{})
          : cuadreServiciosDia(tid, hoy),
      // 9/25: el dueño ve también el cuadre del gym entero.
      auth.isOwner
          ? cuadreServiciosDiaGym(hoy)
          : Future<Map<String, dynamic>>.value(
              const <String, dynamic>{}),
    ]);
    final cuadre = cuadres[0];
    final cuadreGym = cuadres[1];
    // 1.50 A8b-16: si una carga más nueva ya arrancó, esta
    // foto vieja se descarta entera.
    if (!mounted || gen != _genCarga) return;
    setState(() {
      _opsIlegibles = opsIlegibles;
      _esDueno = auth.isOwner;
      _precios = precios;
      _ajustes = ajustes;
      _personas = personas;
      _miTid = tid;
      _agua = agua;
      _misPomos = pomos;
      // 1.39 (Argón M3A-10b): la selección se RECONCILIA en
      // cada carga, no solo la primera: si el pomo elegido
      // dejó de estar activo, se cae al principal del dueño
      // (o al primero) en vez de seguir vendiendo del pomo
      // inactivo con el selector pintando otro.
      _pomoSel = pomoSeleccionadoEntre(pomos, _pomoSel,
          esDueno: auth.isOwner);
      _cuadre = cuadre;
      _cuadreGym = cuadreGym;
      _ventasHoy = ventasHoy;
      _protegidosVentasIds = protegidosVentasIds;
      _reversadas = reversadas;
      _cargando = false;
      _errorCarga = false;
    });
    // 10/25: desglose del pomo seleccionado (dueño) tras la carga.
    _cargarDesglose();
    // 1.29 (Oleada 4, FB-09): estado de mi petición de relleno.
    _cargarEstadoRelleno();
    // Ítem 5: llegada desde el speed dial de Home → el formulario de
    // ese tipo se abre solo, una vez, con lotes y precios ya cargados.
    if (widget.tipoInicial != null && !_dialogoInicialAbierto) {
      _dialogoInicialAbierto = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _vender(widget.tipoInicial!);
      });
    }
  }

  /// 10/25: desglose del pomo seleccionado para el dueño, traído
  /// por pomo (mirrorPorCampo) en vez del espejo completo. Solo
  /// el dueño ve el desglose; el entrenador no lo necesita.
  Future<void> _cargarDesglose() async {
    // 1.50 A8b-17: red de error del desglose (se lanza sin
    // await desde la carga y el selector).
    try {
      await _cargarDesgloseInterno();
    } catch (e) {
      AppLog.error('servicios', 'desglose_fallo', d: '$e');
      _aviso('No se pudo cargar el desglose del pomo.', error: true);
    }
  }

  Future<void> _cargarDesgloseInterno() async {
    final pid = _pomoSel;
    if (!_esDueno || pid == null) return;
    // 1.50 A8b-16: token propio — dos desgloses del MISMO
    // pomo también pueden solaparse y pisarse.
    final gen = ++_genDesglose;
    final ventas = await LocalDb.instance
        .mirrorPorCampo('servicio_ventas', 'pomo_id', pid);
    final salidas = await LocalDb.instance
        .mirrorPorCampo('servicio_salidas', 'pomo_id', pid);
    // Argón Servicios #4: el desglose compone espejo + cola,
    // igual que el saldo de la cabecera.
    final ops = await opsPendientesServicios();
    // 1.28 (M3-C4): autonomía del pomo seleccionado al ritmo
    // de los últimos 30 días (dosis comerciales del espejo).
    // SOLO corre aquí, que ya es territorio del dueño: el
    // entrenador jamás ve el nivel de su pomo (regla dura).
    int? autoDias;
    String? nivel;
    final pomoFila = _misPomos
        .where((l) => (l['id'] as num?)?.toInt() == pid)
        .firstOrNull;
    if (pomoFila != null) {
      final hoyD = ahoraHabana();
      final desdeU =
          DateTime.utc(hoyD.year, hoyD.month, hoyD.day - 29);
      final desdeIso = '${desdeU.year.toString().padLeft(4, '0')}-'
          '${desdeU.month.toString().padLeft(2, '0')}-'
          '${desdeU.day.toString().padLeft(2, '0')}';
      var dosis30 = 0;
      for (final v in ventas) {
        final f = fechaNegocioHabana(v['fecha']);
        if (f.isEmpty || f.compareTo(desdeIso) < 0) continue;
        if (esCasaTolerante(v['casa'])) continue;
        final tipo = '${v['tipo'] ?? ''}';
        if (tipo == 'dosis_sin_agua' || tipo == 'dosis_con_agua') {
          dosis30 += (v['cantidad'] as num?)?.toInt() ?? 1;
        }
      }
      // 1.49 DIN2-4-14 (c): las ventas de dosis aún EN COLA de
      // este pomo también cuentan en el ritmo de 30 días — solo
      // con el espejo, días offline la autonomía salía
      // sobreestimada y el dueño retrasaba el relleno.
      final uuidsEspejoDesglose = <String>{
        for (final v in ventas)
          if ('${v['op_uuid'] ?? ''}'.isNotEmpty) '${v['op_uuid']}',
      };
      for (final op in ops) {
        if ('${op['tipo']}' != 'venta_servicio') continue;
        final uuid = '${op['op_uuid'] ?? ''}';
        if (uuid.isNotEmpty && uuidsEspejoDesglose.contains(uuid)) {
          continue;
        }
        try {
          final p = jsonDecode(op['payload'] as String);
          if (p is! Map) continue;
          if ((p['pomo_id'] as num?)?.toInt() != pid) continue;
          // 20×20 T5 · m056b-02: la exclusión de Casa en
          // la COLA usa el mismo criterio tolerante que
          // la del espejo (esCasaTolerante): con == true
          // estricto, una venta Casa encolada con casa=1
          // contaba dosis y falseaba la autonomía.
          if (esCasaTolerante(p['casa'])) continue;
          final tipo = '${p['tipo'] ?? ''}';
          if (tipo != 'dosis_sin_agua' && tipo != 'dosis_con_agua') {
            continue;
          }
          final f = fechaNegocioHabana(
              '${p['fecha'] ?? op['creada_ts'] ?? ''}');
          if (f.isEmpty || f.compareTo(desdeIso) < 0) continue;
          dosis30 += (p['cantidad'] as num?)?.toInt() ?? 1;
        } catch (_) {}
      }
      autoDias = autonomiaPomoDias(
        saldo: (pomoFila['saldo_local'] as num?)?.toInt() ?? 0,
        dosisVendidas: dosis30,
        diasVentana: 30,
      );
      nivel = nivelAutonomiaPomo(autoDias);
    }
    if (!mounted || _pomoSel != pid || gen != _genDesglose) return;
    setState(() {
      _desgloseVentas = ventas;
      _desgloseSalidas = salidas;
      _desgloseOps = ops;
      _desglosePomoId = pid;
      _autonomiaSelDias = autoDias;
      _nivelSel = nivel;
    });
  }

  /// Actualizar de la sección: baja SOLO las tablas de Servicios
  /// (scope 'servicios') y luego recarga la vista local. La subida
  /// sigue siendo global: la cola se sube en orden y no se puede
  /// partir por sección sin romper la idempotencia.
  /// Da señal siempre: spinner mientras trabaja y aviso al final.
  /// El éxito se detecta por 'ultimo_pull_ts': el scope sync solo
  /// lo actualiza cuando el pull termina bien (los errores los
  /// traga en su stream, no lanza).
  Future<void> _actualizar() async {
    if (_actualizando) return;
    setState(() => _actualizando = true);
    // 1.22 (campo): antes el éxito se infería comparando
    // ultimo_pull_ts antes/después y TODO lo que no fuera un
    // ciclo completo y exitoso se anunciaba «Sin conexión» —
    // también cuando el ciclo ni siquiera corrió porque ya
    // había una sincronización automática en curso (el botón
    // «no funcionaba» y el aviso mentía). Ahora se usa el
    // resultado detallado del motor y cada caso dice la
    // verdad; la vista siempre se recarga con lo local.
    var mensaje = 'Servicios actualizados';
    var esError = false;
    try {
      // 1.34 Campo 2 (P-7): gesto con la regla de Jc —
      // datos frescos (≤10 min) = solo relectura local;
      // viejos = bajar el alcance primero. Y el desenlace
      // dice la verdad, incluida la bajada PARCIAL (T-3).
      final r = await refrescoScopeIron('servicios');
      if (r == null) {
        mensaje = 'Servicios al día, sin cambios';
      } else if (!r.corrio) {
        mensaje = r.motivo == SyncMotivoNoCorrio.sinSesion
            ? 'Sin sesión: vuelve a iniciar sesión para sincronizar'
            : 'Ya hay una sincronización en curso';
      } else if (r.error) {
        mensaje = 'Sin conexión, mostrando datos locales';
        esError = true;
      } else if (r.parcial) {
        // F2B-24: sin jerga — qué pasó, en lenguaje claro.
        mensaje = 'Actualización incompleta: ${r.fallidas} '
            'datos no llegaron; mostrando lo que hay';
        esError = true;
      } else if (r.bajados == 0) {
        mensaje = 'Servicios al día, sin cambios';
      }
    } catch (_) {
      mensaje = 'Sin conexión, mostrando datos locales';
      esError = true;
    }
    await _cargar();
    // 1.50 A8b-18: si el refresco local falló (_cargar lo
    // deja en _errorCarga), no se anuncia éxito: la pantalla
    // puede estar enseñando la foto vieja.
    if (_errorCarga) {
      mensaje = 'La sincronización terminó, pero no se pudo '
          'recargar la vista; toca Reintentar';
      esError = true;
    }
    if (!mounted) return;
    setState(() => _actualizando = false);
    _aviso(mensaje, error: esError);
  }

  Map<String, dynamic>? get _pomoActual {
    for (final l in _misPomos) {
      if ((l['id'] as num?)?.toInt() == _pomoSel) return l;
    }
    return _misPomos.isEmpty ? null : _misPomos.first;
  }

  /// 1.25 Bloque 2: el pomo para vender, con UNA oportunidad
  /// de refresco antes de concluir que no hay pomo.
  ///
  /// El espejo local puede estar viejo: a Duany su app le
  /// dijo «Sin pomo activo» con su pomo ACTIVO en el
  /// servidor (espejo desfasado). Antes de denegar la venta
  /// se sincroniza el alcance de servicios y se relee; solo
  /// si tras un refresco confirmado sigue sin haber pomo se
  /// da el aviso definitivo. Si el refresco no se pudo
  /// confirmar (sin conexión o ciclo en curso), el aviso lo
  /// dice: no se finge una comprobación que no ocurrió.
  Future<Map<String, dynamic>?> _pomoParaVender() async {
    final actual = _pomoActual;
    if (actual != null) return actual;
    var confirmado = false;
    // F2B-24 (037-09): la causa REAL del fallo de sync, desde
    // el motivo del resultado — no un «Conéctate» genérico
    // cuando la causa es la sesión o un ciclo en curso.
    String? motivoSync;
    try {
      // P-7: con datos frescos el espejo local YA es la
      // comprobación (regla de Jc); si están viejos manda
      // el alcance, y una bajada parcial NO confirma.
      final r = await refrescoScopeIron('servicios');
      confirmado = r == null || (r.corrio && !r.error && !r.parcial);
      if (r != null && !confirmado) {
        motivoSync = r.motivo == SyncMotivoNoCorrio.sinSesion
            ? 'no hay sesión iniciada'
            : r.motivo == SyncMotivoNoCorrio.enCurso
                ? 'ya hay una sincronización en curso'
                : r.error
                    ? 'no hay conexión'
                    : 'la bajada llegó incompleta';
      }
    } catch (_) {}
    if (!confirmado) {
      _aviso(
          'No aparece un pomo activo y no pude sincronizar '
          'para comprobarlo'
          '${motivoSync != null ? ' ($motivoSync)' : ''}. '
          'Vuelve a intentarlo.',
          error: true);
      return null;
    }
    await _cargar();
    if (!mounted) return null;
    // 20×20 T3 · m057-03: si la recarga FALLÓ (_cargar
    // lo deja en _errorCarga, no lanza), el espejo puede
    // estar vacío por el fallo — no se concluye «no
    // tienes pomo» de una lectura que no ocurrió.
    if (_errorCarga) {
      _aviso(
          'No pude releer tus pomos en este teléfono: no '
          'puedo afirmar si tienes uno activo. Vuelve a '
          'intentarlo.',
          error: true);
      return null;
    }
    final tras = _pomoActual;
    if (tras != null) return tras;
    _aviso(
        _esDueno
            ? 'Primero abre un bote en Administración para tener principal'
            : 'No tienes un pomo activo: pide uno al dueño',
        error: true);
    return null;
  }

  /// 1.23 S-1 (Argón H-01): el pomo PROPIO del dueño (él es el
  /// titular) del mismo suplemento que [pomo], o null si no
  /// tiene. Cuando el dueño vende «a nombre de: Yo» parado en
  /// el pomo de un entrenador, la dosis sale de este pomo —
  /// nunca del ajeno.
  Map<String, dynamic>? _pomoPrincipalPropio(
      Map<String, dynamic> pomo) {
    final sup = (pomo['suplemento_id'] as num?)?.toInt();
    // 1.49 DIN2-4-06 (c): el nombre promete «principal» — se
    // busca primero el pomo propio marcado es_principal == 1
    // (como ya hacía pomoSeleccionadoEntre); solo si ninguno lo
    // está (espejo legado sin la marca) se cae al primero propio
    // del mismo suplemento, que era el comportamiento anterior.
    Map<String, dynamic>? primeroPropio;
    for (final l in _misPomos) {
      if ((l['titular_tid'] as int?) == _miTid &&
          (l['suplemento_id'] as num?)?.toInt() == sup) {
        if ((l['es_principal'] as num?)?.toInt() == 1) return l;
        primeroPropio ??= l;
      }
    }
    return primeroPropio;
  }

  void _aviso(String msg, {bool error = false}) {
    if (!mounted) return;
    mostrarSnack(context, msg,
        significado:
            error ? SignificadoChip.error : SignificadoChip.neutral);
  }

  // 1.49 (A8b-11): delega en el helper compartido.
  String _limpio(Object e) => textoErrorLimpio(e);

  /// 1.49 (A8b-12): memorización de la «última venta» para
  /// «Otra igual» (M3-B8) en UN sitio — el bloque estaba
  /// copiado en la venta simple y en la múltiple, con los
  /// campos comunes (método, pomo, cliente nulo, vendedor y
  /// fecha reales P-GES-23) escritos dos veces. Cada flujo
  /// aporta su forma y sus roles ya resueltos; el descriptor
  /// resultante es idéntico al de antes.
  Future<void> _memorizarUltimaVentaServicio({
    required Map<String, dynamic> forma,
    required String metodo,
    required int? pomoId,
    required bool casa,
    required bool vendedorEsDueno,
    required int? vendedorId,
    required int? responsableEfectivoId,
  }) async {
    try {
      await LocalDb.instance.setMeta(
        'ultima_venta_servicio',
        jsonEncode({
          ...forma,
          'metodo': metodo,
          'pomo_id': pomoId,
          // 1.39 (Argón M3A-09a): «Otra igual» es para el
          // SIGUIENTE cliente del mostrador: el descriptor
          // nunca arrastra al comprador anterior.
          'cliente_id': null,
          'casa': casa,
          'vendedor_es_dueno': vendedorEsDueno,
          // P-GES-23 (1.48): vendedor y fecha reales.
          'vendedor_id': vendedorId,
          'fecha': hoyHabanaIso(),
          'responsable_efectivo_id': responsableEfectivoId,
        }),
      );
    } catch (_) {}
  }

  // ---------------------------------------------------------------
  // Venta
  // ---------------------------------------------------------------

  Future<Map<String, dynamic>?> _elegirCliente() async {
    // 1.36 H-B3 (136-726): con caché caliente el diálogo abre
    // al instante; sin ella se lee el espejo una vez y queda
    // cacheado hasta la próxima recarga de la pantalla.
    var clientes = _clientesCache;
    if (clientes == null) {
      // 1.50 A8b-17: un fallo de BD al leer el padrón se
      // avisa, no queda como toque mudo en mostrador.
      try {
        clientes = await LocalDb.instance.allMirror('clientes');
      } catch (e) {
        AppLog.error('servicios', 'elegir_cliente_fallo', d: '$e');
        _aviso('No se pudo leer la lista de clientes.', error: true);
        return null;
      }
      clientes.sort((a, b) =>
          '${a['nombre'] ?? ''}'.compareTo('${b['nombre'] ?? ''}'));
      _clientesCache = clientes;
    }
    if (!mounted) return null;
    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _DialogoCliente(clientes: clientes!),
    );
  }

  // 1.26 (auditoría de botones, MEDIA 5): guarda de
  // entrada compartida de los dos flujos de venta. Un
  // doble toque apilaba dos diálogos de venta y confirmar
  // ambos vendía dos veces. Check-and-set síncrono antes
  // del primer await; se libera al cerrar el flujo.
  bool _ventaEnCurso = false;

  Future<void> _vender(String tipo) async {
    if (_ventaEnCurso) return;
    _ventaEnCurso = true;
    try {
      await _venderInterno(tipo);
    } finally {
      _ventaEnCurso = false;
    }
  }

  Future<void> _venderInterno(String tipo) async {
    // Yunque B (YB-SER-01): el servidor exige
    // can_vender_suplementos para TODA venta de servicio
    // (dosis y agua; mapa de permisos_ops). Sin la guarda,
    // el entrenador sin permiso vendía, veía «Venta
    // registrada» y el servidor rebotaba cada op. Guarda
    // DENTRO del flujo (lección H-02): cubre Home, la ficha
    // y esta pantalla, que embocan aquí.
    if (!await permisoOperativoOkConRefresco(context,
        () => PermisosEntrenador().canVenderSuplementos,
        'vender servicios')) {
      return;
    }
    if (!mounted) return;
    // 1.25 Bloque 2: sin pomo a la vista, primero refrescar
    // el espejo (ver _pomoParaVender); el aviso sale de ahí.
    if (tipo != 'agua_suelta' && await _pomoParaVender() == null) {
      return;
    }
    // Ítems 5 y 7 (Argón): el formulario nace posicionado en el
    // primer método HABILITADO del producto.
    // (1.36 H-A2 136-731) sin método activo para el tipo, la
    // venta no se abre: antes caía a 'efectivo' de respaldo y
    // la op nacía condenada a rebotar en el servidor.
    // 1.39 (Argón M3A-03c): el corte NO aplica al dueño — su
    // Consumo Casa no cobra y no depende de los métodos (el
    // diálogo ya sabe trabajar sin métodos activos y deja
    // confirmar la Casa); para el entrenador el corte sigue.
    if (!_esDueno &&
        primerMetodoServicioActivo(_ajustes, tipo) == null) {
      _aviso(
          'No hay ningún método de pago activo para este '
          'servicio: actívalo en los precios de Servicios.',
          error: true);
      return;
    }
    final metodoInicial =
        primerMetodoServicioActivo(_ajustes, tipo) ?? 'efectivo';
    // 1.25 T34: tope SILENCIOSO del selector de cantidad de
    // dosis = saldo del pomo a la vista SOLO para el dueño
    // (él sí ve el número). Yunque B (YB-SER-03): para el
    // entrenador el tope era el saldo y el selector se
    // apagaba justo en él: la cifra «ciega» se infería
    // contando toques. El entrenador topa contra el centinela
    // del pomo ciego (999999), como en la venta múltiple, y
    // el servidor sigue validando el stock de verdad. Sin
    // pomo o sin saldo conocido, 1: los guardas de registro
    // mandan.
    var topeCantidad = 1;
    if (tipo != 'agua_suelta' && _pomoActual != null) {
      if (_esDueno) {
        final saldo = await saldoPomoLocal(
            enteroToleranteServicio(_pomoActual!['id']));
        if (saldo > 1) topeCantidad = saldo;
      } else {
        topeCantidad = 999999;
      }
    }
    // Ítem 8 (solo el dueño los usa): roles de la venta. Precarga de
    // Argón: la venta nace «a nombre de» el titular del pomo (para el
    // entrenador y para el agua, de sí mismo) y el responsable del
    // efectivo sigue al vendedor.
    final pomoTitularTid = tipo == 'agua_suelta'
        ? _miTid
        : ((_pomoActual!['titular_tid'] as int?) ?? _miTid);
    // 20×20 T3 · m058-01: las validaciones que dependen de
    // vendedorSel (S-1: dueño «a nombre de: Yo» parado en
    // pomo ajeno sin pomo propio; 136-720: tope contra el
    // saldo del pomo propio) se juzgan DENTRO del diálogo:
    // el llamador calcula aquí el pomo propio y su saldo y
    // el diálogo los recibe; descubrirlas tras cerrar
    // perdía el formulario entero.
    Map<String, dynamic>? pomoPropioDelDueno;
    int? saldoPomoPropio;
    if (_esDueno &&
        tipo != 'agua_suelta' &&
        _pomoActual != null &&
        pomoTitularTid != _miTid) {
      pomoPropioDelDueno = _pomoPrincipalPropio(_pomoActual!);
      if (pomoPropioDelDueno != null) {
        saldoPomoPropio = await saldoPomoLocal(
            enteroToleranteServicio(pomoPropioDelDueno['id']));
      }
    }
    // 1.30 (Oleada 7, clase B): el diálogo de venta es un
    // StatefulWidget dueño de comisionCtrl y de su estado
    // (antes el controlador se creaba aquí y nunca se
    // liberaba). Devuelve las elecciones por Navigator.pop;
    // cancelar devuelve null.
    final datosVenta = await showDialog<_ResultadoVentaServicio>(
      context: context,
      builder: (ctx) => _DialogoVentaServicio(
        tipo: tipo,
        topeCantidad: topeCantidad,
        pomoTitularTid: pomoTitularTid,
        metodoInicial: metodoInicial,
        ajustes: _ajustes,
        aguaSaldo: _agua.saldo,
        personas: _personas,
        miTid: _miTid,
        esDueno: _esDueno,
        // 1.49 DIN2-4-07 (c): la precarga editable ya no redondea
        // la comisión vigente a entero (toStringAsFixed(0)
        // subía 50.5 a 51 en silencio); los decimales viajan.
        comisionInicial: ((_precios?.comision ?? 50) % 1 == 0)
            ? (_precios?.comision ?? 50).toStringAsFixed(0)
            : (_precios?.comision ?? 50).toStringAsFixed(2),
        alElegirCliente: _elegirCliente,
        clienteInicial: widget.clientePreseleccionado,
        // 20×20 T3 · m058-01: ver el cálculo previo al diálogo.
        duenoSinPomoPropio: _esDueno &&
            tipo != 'agua_suelta' &&
            pomoTitularTid != _miTid &&
            pomoPropioDelDueno == null,
        saldoPomoPropio: saldoPomoPropio,
      ),
    );
    if (datosVenta == null) return;
    final cliente = datosVenta.cliente;
    final paraDuenoCasa = datosVenta.paraDuenoCasa;
    final metodo = datosVenta.metodo;
    final cantidad = datosVenta.cantidad;
    final vendedorSel = datosVenta.vendedorSel;
    final responsableSel = datosVenta.responsableSel;
    // T16 (1.20): aviso si ya hay una venta de servicio
    // igual en la cola (doble toque o reintento).
    final cidServ = (cliente?['id'] as num?)?.toInt();
    // Rectificación 2026-11-23: la venta nueva a un cliente
    // Casa ya no es Casa; el matching de duplicado compara
    // contra el modo real de ESTA venta (solo dueño).
    final casaServ = paraDuenoCasa;
    final sigueServ = await confirmarSiPareceDuplicado(
      context,
      tipo: 'venta_servicio',
      coincide: (p) =>
          // Argón Servicios #8 + 1.39 (Argón M3A-08): el
          // predicado puro pareceDuplicadaVentaSimple — entre
          // dosis avisa aunque cambie el subtipo; sin cliente
          // no avisa (comercio normal) SALVO el Consumo Casa
          // del dueño, que no lleva cliente; y entre dosis
          // con cantidad > 1 no exige igualdad exacta (una
          // múltiple mixta previa deja ops parciales).
          pareceDuplicadaVentaSimple(p,
              tipo: tipo,
              cantidad: cantidad,
              clienteId: cidServ,
              casa: casaServ),
      descripcion: 'una venta de '
          '${tipo == 'dosis_sin_agua' ? 'dosis' : tipo == 'dosis_con_agua' ? 'dosis con agua' : tipo == 'agua_suelta' ? 'agua' : 'servicio'}'
          ' x$cantidad',
    );
    if (!sigueServ) return;
    // 1.23 S-1 (Argón H-01a): dueño + pomo de un entrenador +
    // «A nombre de: Yo» → la dosis sale del pomo principal
    // PROPIO del mismo suplemento; si no tiene uno, se bloquea
    // aquí con el motivo. Antes salía del pomo ajeno con
    // comisión 0 y el cartel «vendida por el dueño de tu pomo».
    var pomoVenta = _pomoActual;
    if (tipo != 'agua_suelta' &&
        _esDueno &&
        vendedorSel == _miTid &&
        pomoTitularTid != _miTid) {
      pomoVenta = _pomoPrincipalPropio(_pomoActual!);
      if (pomoVenta == null) {
        _aviso(
            'Vendes a tu nombre pero no tienes un pomo propio '
            'de este suplemento: abre uno en Administración o '
            'vende a nombre del titular del pomo',
            error: true);
        return;
      }
    }
    // (136-720) revalidación del tope contra el pomo EFECTIVO:
    // el selector topó contra el pomo a la vista, pero si el
    // dueño vende «a nombre de: Yo» desde el pomo de un
    // entrenador, la venta sale de SU pomo principal — cuyo
    // saldo puede ser menor que la cantidad elegida.
    if (_esDueno &&
        tipo != 'agua_suelta' &&
        pomoVenta != null &&
        !identical(pomoVenta, _pomoActual)) {
      final saldoEfectivo =
          await saldoPomoLocal(enteroToleranteServicio(pomoVenta['id']));
      if (cantidad > saldoEfectivo) {
        _aviso(
            'Tu pomo principal solo tiene $saldoEfectivo dosis: '
            'ajusta la cantidad o vende a nombre del titular.',
            error: true);
        return;
      }
    }
    // 1.50 A8b-23: el precio cobrado se FIJA aquí, antes de
    // registrar y de cualquier recarga — el recibo enseña el
    // precio de LA VENTA, no el que _ajustes tenga después.
    final precioUnitVenta = precioServicioMetodo(_ajustes, tipo, metodo);
    // Declarada fuera: el posproceso (hoja de cierre) la usa
    // tras el punto de no retorno.
    late final List<String> opUuidsVenta;
    try {
      // 1.28 (M3-A3): una dosis con cantidad > 1 va por la vía
      // MÚLTIPLE (grupo). La simple lanzaba «La dosis se vende
      // de una en una; para varias usa venta múltiple» aunque
      // el propio diálogo dejaba subir el contador (el dueño,
      // hasta el saldo de su pomo): la venta principal de un
      // mostrador —varias dosis de una vez— era imposible sin
      // abrir el otro diálogo. La múltiple compone el mismo
      // plan (sin agua → todas sin agua; con agua → todas con
      // agua) y devuelve la lista de ops para el mismo
      // Deshacer de grupo.
      // Rectificación de Jc (2026-11-23): la venta a un
      // cliente con Cuenta a la Casa lleva comisión y
      // responsable como cualquier venta; solo el consumo
      // propio del dueño (paraDuenoCasa) los omite.
      // 1.39 (Argón M3A-01): el agua suelta jamás lleva
      // comisión editable (regla A5): sin override posible
      // desde el formulario, como ya impone el payload.
      // 20×20 T5 · m059-03: la comisión tecleada se
      // parsea con el parser único y, si no se entiende,
      // se avisa que manda la de siempre — antes caía al
      // valor por defecto en silencio y se cobraba otra
      // comisión sin que nadie lo viera.
      final comisionTextoForm = datosVenta.comisionTexto.trim();
      final comisionParseada = comisionTextoForm.isEmpty
          ? null
          : parsearMontoTeclado(comisionTextoForm);
      if (comisionTextoForm.isNotEmpty && comisionParseada == null) {
        _aviso(
            'La comisión escrita no se entendió: se usó la '
            'comisión de siempre.',
            error: true);
      }
      final comisionForm = _esDueno &&
              tipo != 'agua_suelta' &&
              vendedorSel != _miTid &&
              !paraDuenoCasa
          ? (comisionParseada ?? _precios?.comision)
          : null;
      final responsableForm = _esDueno &&
              !paraDuenoCasa &&
              metodo == 'efectivo'
          ? responsableSel
          : null;
      if (tipo != 'agua_suelta' && cantidad > 1) {
        opUuidsVenta = await registrarVentaMultipleServicio(
          pomoId: enteroToleranteServicio(pomoVenta!['id']),
          dosisN: cantidad,
          pomosM: tipo == 'dosis_con_agua' ? cantidad : 0,
          clienteId: (cliente?['id'] as num?)?.toInt(),
          metodo: metodo,
          casa: paraDuenoCasa,
          beneficiario: paraDuenoCasa ? 'dueno' : null,
          vendedorEsDueno: _esDueno && vendedorSel == _miTid,
          actorEsDueno: _esDueno,
          vendedorId: _esDueno ? vendedorSel : null,
          responsableEfectivoId: responsableForm,
          comisionUnitaria: comisionForm,
          // Mismos topes que el diálogo múltiple: el dueño,
          // contra el saldo del pomo de la venta; el
          // entrenador, sin tope local (el servidor manda).
          topeDosis: _esDueno
              ? ((pomoVenta['saldo_local'] as num?)?.toInt() ?? 0)
              : 999999,
          topePomos: _agua.saldo,
        );
      } else {
        opUuidsVenta = [
          await registrarVentaServicio(
            tipo: tipo,
            pomoId: tipo == 'agua_suelta'
                ? null
                : enteroToleranteServicio(pomoVenta!['id']),
            cantidad: cantidad,
            clienteId: (cliente?['id'] as num?)?.toInt(),
            metodo: metodo,
            casa: paraDuenoCasa,
            beneficiario: paraDuenoCasa ? 'dueno' : null,
            // Ítem 8: el vendedor es el dueño solo si vende a su nombre.
            vendedorEsDueno: _esDueno && vendedorSel == _miTid,
          actorEsDueno: _esDueno,
            vendedorId: _esDueno ? vendedorSel : null,
            responsableEfectivoId: responsableForm,
            comisionUnitaria: comisionForm,
          ),
        ];
      }
      // 1.28 (M3-B8): la última venta de este teléfono queda
      // memorizada para el «Otra igual» de Mi Turno. Solo
      // entrenador (la tarjeta de venta rápida es suya) y
      // nunca con beneficiario «dueño» (esa forma no se
      // repite sin su selector).
      if (!_esDueno && !paraDuenoCasa) {
        // Rectificación 2026-11-23: la venta a un cliente
        // Casa ya es una venta normal cobrada; el descriptor
        // de repetición nunca nace Casa (casa: false).
        await _memorizarUltimaVentaServicio(
          forma: tipo != 'agua_suelta' && cantidad > 1
              ? {
                  'forma': 'multiple',
                  'dosis_n': cantidad,
                  'pomos_m': tipo == 'dosis_con_agua' ? cantidad : 0,
                }
              : {
                  'forma': 'simple',
                  'tipo': tipo,
                  'cantidad': cantidad,
                },
          metodo: metodo,
          pomoId: tipo == 'agua_suelta'
              ? null
              : enteroToleranteServicio(pomoVenta!['id']),
          casa: false,
          vendedorEsDueno: _esDueno && vendedorSel == _miTid,
          vendedorId: _esDueno ? vendedorSel : _miTid,
          responsableEfectivoId: responsableForm,
        );
      }
    } catch (e) {
      _aviso(_limpio(e), error: true);
      return;
    }
    // 1.50 A8b-23: punto de no retorno — la venta YA quedó
    // encolada. Lo que sigue (recarga y hoja de cierre) va en
    // su propio try: un fallo ahí NUNCA se anuncia como
    // «venta fallida», que inducía a revender y duplicar.
    try {
      // 1.35 (UI-02): la venta de servicio guardada se siente.
      Tacto.confirmacion();
      final cobradoEn = ahoraHabana();
      await _cargar();
      // F3B-09 (1.48): la venta rápida cierra con su HOJA DE
      // CIERRE — el recibo de lo registrado y «Listo»
      // primario. El Deshacer de la dosis (v1.13.0 E3, 15 s
      // exactos desde el cobro) vive DENTRO de la hoja, con
      // la misma ventana de negocio; la venta múltiple
      // conserva su barra de siempre (_mostrarDeshacer).
      if (!mounted) return;
      await _hojaCierreVenta(
        tipo: tipo,
        cantidad: cantidad,
        clienteNombre: (cliente?['nombre'] as String?),
        paraDuenoCasa: paraDuenoCasa,
        metodo: metodo,
        // 1.50 A8b-23: el precio fijado al vender, no el
        // recalculado tras la recarga.
        precioUnit: precioUnitVenta,
        opUuids: opUuidsVenta,
        cobradoEn: cobradoEn,
      );
    } catch (e) {
      AppLog.error('servicios', 'cierre_venta_fallo', d: '$e');
      _aviso('Venta registrada; no se pudo mostrar el recibo.');
    }
  }

  /// Controlador de la barra Deshacer viva (1.23): se cierra
  /// al salir de la pantalla para que no «quede volando»
  /// sobre Home (reporte de campo de Jc, 2026-11-03).
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>?
      _ctrlDeshacer;

  /// Snackbar Deshacer E3: duración VISUAL de 8 s (B6,
  /// [kDuracionVisualDeshacer]); la ventana de negocio en BD
  /// sigue siendo de 15 s — si la op sigue 'pendiente' y no
  /// pasaron 15 s, se borra la venta completa (en múltiple,
  /// todo el grupo). Si no, solo cabe Reversión.
  void _mostrarDeshacer(List<String> opUuids, DateTime cobradoEn) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    // Panel Bloque 4: la barra pasa por el mecanismo central
    // (mostrarSnackControladoEnMessenger) — queda registrada
    // como P2 (tiene acción) y un aviso automático posterior
    // no puede matarla en sus primeros 3 s con un
    // clearSnackBars; el helper ya reemplaza lo anterior,
    // fija persist: false y devuelve el controlador para
    // poder cerrarla en dispose.
    _ctrlDeshacer = mostrarSnackControladoEnMessenger(
      messenger,
      // 1.36 H-B3 (136-725): la barra DICE la ventana real
      // (15 s, la de puedeDeshacerVenta) — la duración visual
      // de 8 s es la holgura adjudicada por Argón B6 para
      // que el toque alcance a procesarse, y sin el dato el
      // usuario no sabía cuánto le quedaba.
      // 1.50 A8b-26: texto ESTABLE — antes componía los
      // segundos restantes una sola vez y la barra seguía
      // diciendo «en 15 s» con la ventana ya vencida. La
      // ventana de negocio (15 s) la sigue guardando la BD.
      'Venta registrada · Puedes deshacer en los próximos 15 s',
      significado: SignificadoChip.exito,
      duracion: kDuracionVisualDeshacer,
      accion: 'Deshacer',
      alAccion: () async {
        await _deshacerVentaRegistrada(opUuids, cobradoEn, messenger);
      },
    );
  }

  /// El Deshacer efectivo de una venta registrada (E3):
  /// feedback sobre el messenger CAPTURADO, sin gate
  /// mounted (H-01 mitad 2, Argón B6) — si el usuario salió
  /// de Servicios, el resultado de su toque no se traga en
  /// silencio. Solo el refresco de ESTA pantalla depende
  /// de mounted. Lo comparten la barra de la venta múltiple
  /// y la hoja de cierre de la venta rápida (F3B-09).
  Future<void> _deshacerVentaRegistrada(List<String> opUuids,
      DateTime cobradoEn, ScaffoldMessengerState messenger) async {
    final ok = await deshacerVentaServicio(opUuids, cobradoEn);
    if (ok) {
      mostrarSnackEnMessenger(messenger, 'Venta deshecha');
      if (mounted) await _cargar();
    } else {
      mostrarSnackEnMessenger(messenger,
          'Ya no se puede deshacer: solo cabe Reversión',
          significado: SignificadoChip.error);
    }
  }

  /// F3B-09 (1.48): hoja de cierre de la venta rápida — la
  /// misma anatomía de recibo de la revisión del diálogo
  /// (filaReciboVenta), con «Listo» como acción primaria y
  /// el Deshacer dentro de su ventana de 15 s.
  /// 20×20 T3 · m060a-04: la ventana de Deshacer cubre
  /// TAMBIÉN el agua suelta — su op vive en la misma cola
  /// con la misma ventana de negocio (deshacerVentaServicio
  /// no distingue tipos); antes la hoja la dejaba fuera y
  /// un error con el agua solo tenía la Reversión.
  Future<void> _hojaCierreVenta({
    required String tipo,
    required int cantidad,
    required String? clienteNombre,
    required bool paraDuenoCasa,
    required String metodo,
    required double precioUnit,
    required List<String> opUuids,
    required DateTime cobradoEn,
  }) async {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppEspacio.lg, 0,
              AppEspacio.lg, AppEspacio.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.check_circle_rounded,
                      color: AppColores.exito),
                  const SizedBox(width: AppEspacio.sm),
                  Text('Venta registrada',
                      style: AppTexto.subtitulo),
                ],
              ),
              const SizedBox(height: AppEspacio.sm),
              filaReciboVenta(
                  'Producto', etiquetaTipoServicio(tipo)),
              filaReciboVenta(
                'Cliente',
                paraDuenoCasa
                    ? 'Consumo del dueño (Casa)'
                    : (clienteNombre ?? 'Sin identificar'),
              ),
              filaReciboVenta(
                tipo == 'agua_suelta' ? 'Pomos' : 'Dosis',
                '× $cantidad',
              ),
              if (!paraDuenoCasa)
                filaReciboVenta(
                  'Método',
                  metodo == 'efectivo'
                      ? 'Efectivo'
                      : 'Transferencia',
                ),
              const Divider(height: 20),
              filaReciboVenta(
                'Total',
                paraDuenoCasa
                    ? 'Sin cobro'
                    : '${fmtMonto(precioUnit * cantidad)} CUP',
                heroe: true,
              ),
              const SizedBox(height: AppEspacio.md),
              // 20×20 T3 · m060a-04: el Deshacer vive en
              // la hoja para TODO tipo de venta (también
              // el agua suelta), en su ventana de 15 s.
              // 1.50 A8b-26: la cuenta baja EN VIVO (antes
              // se componía una vez y quedaba congelada).
              _TextoDeshacerVivo(cobradoEn: cobradoEn),
              const SizedBox(height: AppEspacio.sm),
              OutlinedButton(
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  await _deshacerVentaRegistrada(
                      opUuids, cobradoEn, messenger);
                },
                child: const Text('Deshacer'),
              ),
              const SizedBox(height: AppEspacio.sm),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Listo'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// S1 (estéticas 1.19): medidor fino con el número exacto. La
  /// barra es solo un vistazo (llena a partir de 20); el número
  /// manda. Rojo cuando está bajo: pomos ≤ 10 (umbral con
  /// fundamento de Argón, Q7 del dashboard) y dosis del pomo ≤ 5.
  Widget _medidor(String etiqueta, int valor, int umbralBajo) {
    final frac = (valor / 20).clamp(0.0, 1.0);
    final color = valor <= umbralBajo
        ? AppColores.error
        : valor <= umbralBajo * 2
            ? AppColores.alerta
            : AppColores.exito;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(etiqueta, style: AppTexto.secundario),
            // 1.36 H-B3 (136-725): el contador cruza con
            // AnimatedSwitcher al cambiar (antes saltaba por
            // setState sin transición).
            AnimatedSwitcher(
              // UI136-07: por la guarda de «Reducir movimiento».
              duration: AppMovimiento.resuelta(
                  context, AppMovimiento.corta),
              child: Text('$valor',
                  key: ValueKey('$etiqueta-$valor'),
                  style: AppTexto.cuerpo.copyWith(
                      fontWeight: FontWeight.bold, color: color)),
            ),
          ],
        ),
        const SizedBox(height: 2),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadio.circular),
          child: LinearProgressIndicator(
            value: frac,
            minHeight: 6,
            backgroundColor:
                AppColores.borde(context).withValues(alpha: 0.3),
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }

  /// v1.13.0 (Bloque 4, B2 + D1): venta múltiple con contadores N/M.
  /// N dosis (2 ≤ N ≤ tope) y M pomos (0 ≤ M ≤ N, topado a pomos).
  /// El dueño tiene tope local (saldo del pomo); el entrenador es
  /// ciego al pomo y no tiene tope local (el servidor aplica).
  Future<void> _ventaMultiple() async {
    // 1.26 (MEDIA 5): misma guarda que _vender.
    if (_ventaEnCurso) return;
    _ventaEnCurso = true;
    try {
      await _ventaMultipleInterno();
    } finally {
      _ventaEnCurso = false;
    }
  }

  Future<void> _ventaMultipleInterno() async {
    // Yunque B (YB-SER-01): misma guarda que _venderInterno.
    if (!await permisoOperativoOkConRefresco(context,
        () => PermisosEntrenador().canVenderSuplementos,
        'vender servicios')) {
      return;
    }
    if (!mounted) return;
    final pomo = await _pomoParaVender();
    if (pomo == null) return;
    final topeDosis =
        _esDueno ? ((pomo['saldo_local'] as num?)?.toInt() ?? 0) : 999999;
    if (_esDueno && topeDosis < 2) {
      // 20×20 T5 · m060b-02: con UNA dosis el camino es
      // la venta simple, y el aviso lo dice — el genérico
      // «no quedan suficientes» abortaba sin salida aun
      // quedando dosis vendible.
      _aviso(
          topeDosis == 1
              ? 'Solo queda 1 dosis en el pomo: véndela '
                  'con «Dosis» (la múltiple es de 2 en '
                  'adelante)'
              : 'No quedan dosis en el pomo',
          error: true);
      return;
    }
    final topePomos = _agua.saldo;
    var n = 2;
    var m = 0;
    Map<String, dynamic>? cliente;
    // 1.15 V7: Casa para el dueño (mismo trato que la venta simple).
    var paraDuenoCasa = false;
    // Argón Servicios #1 (CRÍTICO): la múltiple nace «a nombre
    // de» el titular del pomo seleccionado, igual que la venta
    // simple. Antes viajaba siempre como venta del dueño:
    // vendiendo desde el pomo de un entrenador, la comisión
    // salía en 0 y el efectivo se le cargaba al dueño, aunque
    // el stock sí salía del pomo del entrenador.
    // 1.23 S-2 (Argón H-01b): la múltiple gana los selectores
    // «A nombre de» y «Efectivo lo entrega» de la venta simple
    // (antes el vendedor quedaba fijo en el titular del pomo y
    // el efectivo se cargaba siempre a su gaveta, cobrara
    // quien cobrara).
    // 20×20 T5 · m061a-01: el vendedor nace del pomo
    // DEVUELTO por _pomoParaVender (con lector
    // tolerante), no de un `_pomoActual!` con cast duro
    // que podía reventar o leer otro pomo.
    var vendedorSel =
        enteroToleranteServicio(pomo['titular_tid']) ?? _miTid;
    var responsableSel = vendedorSel;
    final titularPomoTid = vendedorSel;
    // Argón Servicios #2: los métodos ofrecidos son la
    // INTERSECCIÓN de los activos de los componentes presentes
    // (con agua si m > 0, sin agua si m < n), recalculada en
    // vivo al mover los contadores. Antes solo mandaba
    // dosis_con_agua: una venta de puras raciones podía quedar
    // bloqueada sin motivo, y una mixta podía ofrecer una
    // transferencia que la subventa sin agua rechazaba.
    // 1.23 S-5 (Argón H-04): además de «activo», el componente
    // PRESENTE en la mezcla debe tener precio > 0 — antes un
    // componente sin precio fijado ofrecía el método y la
    // venta explotaba al final en el payload con total 0.
    List<String> metodosPara(int nn, int mm) => <String>[
          for (final x in const ['efectivo', 'transferencia'])
            if ((mm <= 0 ||
                    (metodoServicioActivo(
                            _ajustes, 'dosis_con_agua', x) &&
                        precioServicioMetodo(
                                _ajustes, 'dosis_con_agua', x) >
                            0)) &&
                (mm >= nn ||
                    (metodoServicioActivo(
                            _ajustes, 'dosis_sin_agua', x) &&
                        precioServicioMetodo(
                                _ajustes, 'dosis_sin_agua', x) >
                            0)))
              x,
        ];
    var metodosActivos = metodosPara(n, m);
    var metodo = metodosActivos.isNotEmpty
        ? metodosActivos.first
        : (primerMetodoServicioActivo(_ajustes, 'dosis_sin_agua') ??
            'efectivo');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          // Argón Servicios #2: métodos vivos según la mezcla
          // actual; si el elegido dejó de ser válido, se corrige
          // al primero disponible.
          metodosActivos = metodosPara(n, m);
          if (metodosActivos.isNotEmpty &&
              !metodosActivos.contains(metodo)) {
            metodo = metodosActivos.first;
          }
          // 1.14 (D14): carnet + edad del elegido, para verificar
          // antes de confirmar la venta.
          final subCliente =
              cliente == null ? '' : subtituloClienteVenta(cliente!);
          // 1.15 V7: esCasaCliente identifica al cliente con
          // cuenta_casa=1 (solo alimenta el distintivo).
          // 1.39 (Argón M3A-06): cuenta_casa puede venir
          // bool/texto según la serialización — el punto
          // tolerante único es LocalDb.cuentaCasaDe (un cast
          // duro reventaba el diálogo entero).
          final esCasaCliente =
              cliente != null && LocalDb.cuentaCasaDe(cliente!);
          // Rectificación de Jc (2026-11-23): total/comisión
          // cero y método omitido SOLO en el consumo propio
          // del dueño; al cliente con Cuenta a la Casa se le
          // cobra como a cualquiera.
          final esCasa = paraDuenoCasa;
          // 1.23 S-1/S-2: si el dueño vende «a nombre de: Yo»
          // desde el pomo de un entrenador, la múltiple sale
          // del pomo principal PROPIO del mismo suplemento
          // (tope y descuento de ese pomo); sin pomo propio,
          // Cobrar se bloquea con el motivo visible abajo.
          final pomoEfectivo = (_esDueno &&
                  vendedorSel == _miTid &&
                  titularPomoTid != _miTid)
              ? _pomoPrincipalPropio(pomo)
              : pomo;
          final topeEfectivo = pomoEfectivo == null
              ? 0
              : _esDueno
                  ? ((pomoEfectivo['saldo_local'] as num?)?.toInt() ??
                      0)
                  : 999999;
          if (topeEfectivo >= 2 && n > topeEfectivo) {
            n = topeEfectivo;
          }
          // (1.36 H-A2 136-720) al cambiar el titular cambia el
          // pomo efectivo (y con él n): m se re-topa en el acto —
          // m = min(m, n, topePomos) — en vez de quedar por
          // encima de las dosis o del agua disponible.
          if (m > n) m = n;
          if (m > topePomos) m = topePomos;
          final precioSin =
              precioServicioMetodo(_ajustes, 'dosis_sin_agua', metodo);
          final precioCon =
              precioServicioMetodo(_ajustes, 'dosis_con_agua', metodo);
          final resumen = totalesVentaMultipleServicio(
            esCasa: esCasa,
            dosisN: n,
            pomosM: m,
            precioSinAgua: precioSin,
            precioConAgua: precioCon,
            // Argón Servicios #1: si la venta es del propio
            // dueño (su pomo), la comisión real es 0 y el
            // diálogo lo muestra así; desde el pomo de un
            // entrenador, la comisión estándar es la suya.
            // 1.39 (Argón M3A-04): la comisión mostrada sigue
            // la regla A5 del payload vía el helper puro — el
            // entrenador vendiendo lo suyo veía 0 aquí y el
            // payload cobraba 50 (la condición vieja no
            // exigía ser dueño).
            comisionUnitaria: comisionMostradaVentaMultiple(
                esDueno: _esDueno,
                vendedorSel: vendedorSel,
                miTid: _miTid,
                esCasa: esCasa,
                comisionBase: _precios?.comision ?? 50),
          );
          final total = resumen.total;
          final comision = resumen.comision;
          return DialogoApp(
            titulo: 'Venta múltiple',
            iconoTitulo: Icons.library_add_rounded,
            contenido: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!_esDueno)
                  const Text(
                    'Tu pomo es ciego: sin tope local de dosis. '
                    'El servidor aplica la venta.',
                    style: AppTexto.secundario,
                  ),
                if (_esDueno) ...[
                  _medidor('Dosis en el pomo', topeEfectivo, 5),
                  const SizedBox(height: 8),
                ],
                _medidor('Pomos en stock', topePomos,
                    kUmbralStockPomosAgua),
                const SizedBox(height: 12),
                InkWell(
                  onTap: () async {
                    final sel = await _elegirCliente();
                    if (sel != null) {
                      setD(() {
                        cliente = sel;
                        paraDuenoCasa = false;
                      });
                    }
                  },
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppEspacio.md, vertical: 10),
                    decoration: BoxDecoration(
                      border: Border.all(color: AppColores.borde(context)),
                      borderRadius: BorderRadius.circular(AppRadio.md),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.person_search_rounded, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            cliente == null
                                ? 'Elegir cliente'
                                : '${cliente!['nombre']}'
                                    '${subCliente.isEmpty ? '' : ' · $subCliente'}',
                            style: AppTexto.cuerpo,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // 1.15 V7: consumo Casa del dueño (solo dueño y
                // sin cliente elegido), igual que la venta simple.
                if (esCasaCliente)
                  // P-GES-52: la Cuenta Casa de un cliente NO
                  // exime la venta — el chip lo dice para que
                  // nadie la confunda con el consumo sin cobro
                  // del dueño.
                  const ChipEstado.semantico(
                    texto: 'Cuenta Casa · se cobra igual',
                    significado: SignificadoChip.alerta,
                    icono: Icons.star_rounded,
                  ),
                if (_esDueno && cliente == null)
                  // 20×20 T5 · m062aa-02: la opción Casa
                  // va PLEGADA (una fila que se despliega),
                  // no un CheckboxListTile completo siempre
                  // desplegado en cada venta sin cliente.
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(
                        paraDuenoCasa
                            ? 'Consumo Casa (para el dueño) · marcado'
                            : 'Consumo Casa (para el dueño)',
                        style: AppTexto.cuerpo),
                    children: [
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Es consumo del dueño: '
                            'sin cobro'),
                        value: paraDuenoCasa,
                        onChanged: (v) => setD(() {
                          paraDuenoCasa = v ?? false;
                          // m062b-01/h6-01: al marcar Casa,
                          // el vendedor se normaliza al
                          // TITULAR del pomo (la fuente del
                          // stock): un «Yo» residual sin
                          // pomo propio dejaba Cobrar
                          // apagado y sin salida.
                          if (paraDuenoCasa) {
                            vendedorSel = titularPomoTid;
                            responsableSel = vendedorSel;
                          }
                        }),
                      ),
                    ],
                  ),
                const SizedBox(height: 12),
                // 1.25 T120 (F4-19): los dos contadores van en un
                // Wrap — antes compartían una fila fija y con la
                // letra del sistema grande el diálogo desbordaba.
                Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 20×20 T5 · m062aa-04: el
                        // mínimo se ROTULA (el menos se
                        // apaga en 2 sin decir por qué).
                        const Text('Dosis (mín. 2):'),
                        IconButton(
                          onPressed:
                              n > 2 ? () => setD(() => n--) : null,
                          icon: const Icon(
                              Icons.remove_circle_outline_rounded),
                        ),
                        Text('$n', style: AppTexto.titulo),
                        IconButton(
                          onPressed: n < topeEfectivo
                              ? () => setD(() => n++)
                              : null,
                          icon: const Icon(
                              Icons.add_circle_outline_rounded),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Pomos:'),
                        IconButton(
                          onPressed:
                              m > 0 ? () => setD(() => m--) : null,
                          icon: const Icon(
                              Icons.remove_circle_outline_rounded),
                        ),
                        Text('$m', style: AppTexto.titulo),
                        IconButton(
                          onPressed: m < n && m < topePomos
                              ? () => setD(() => m++)
                              : null,
                          icon: const Icon(
                              Icons.add_circle_outline_rounded),
                        ),
                      ],
                    ),
                  ],
                ),
                // 1.23 S-2: roles de la venta (solo el dueño),
                // la misma lógica de la venta simple: «A nombre
                // de» ofrece solo al titular del pomo y a «Yo»
                // (regla de Jc 2026-10-29 para dosis).
                // 1.15 V7: Casa no ofrece método de cobro.
                if (!esCasa && metodosActivos.length > 1) ...[
                  const SizedBox(height: 8),
                  SegmentedButton<String>(
                    segments: [
                      for (final x in metodosActivos)
                        ButtonSegment(
                            value: x,
                            label: Text(x == 'efectivo'
                                ? 'Efectivo'
                                : 'Transferencia')),
                    ],
                    selected: {metodo},
                    onSelectionChanged: (s) =>
                        setD(() => metodo = s.first),
                  ),
                ],
                if (_esDueno &&
                    !esCasa &&
                    titularPomoTid != null &&
                    titularPomoTid != _miTid) ...[
                  const SizedBox(height: 8),
                  // Ronda 3: fila rótulo+selector de la casa
                  // (_FilaRotuloSelector) — el rótulo cede
                  // con elipsis SOLO si la escala lo exige
                  // (B-4) y el selector se queda el resto de
                  // la fila (fuera el reparto 50/50).
                  _FilaRotuloSelector(
                    rotulo: 'A nombre de:',
                    selector: SelectorIron<int?>(
                      valor: vendedorSel,
                      tituloPanel: 'A nombre de',
                      opciones: [
                        if (titularPomoTid != null &&
                            titularPomoTid != _miTid)
                          OpcionSelector<int?>(
                              titularPomoTid,
                              _personas[titularPomoTid] ??
                                  'Entrenador'),
                        if (_miTid != null)
                          OpcionSelector<int?>(_miTid, 'Yo (dueño)'),
                      ],
                      alCambiar: (v) => setD(() {
                        // 20×20 T5 · m062b-02/h6-05: el
                        // responsable solo sigue al
                        // vendedor si VENÍA siguiéndolo;
                        // un retorno null no conserva al
                        // vendedor forzando al responsable,
                        // y una entrega asignada a mano
                        // («Yo») no se borra al cambiar
                        // de vendedor.
                        if (v == null || v == vendedorSel) return;
                        final seguiaAlVendedor =
                            responsableSel == vendedorSel;
                        vendedorSel = v;
                        if (seguiaAlVendedor) {
                          responsableSel = vendedorSel;
                        }
                      }),
                    ),
                  ),
                  if (metodo == 'efectivo' &&
                      vendedorSel != _miTid)
                    _FilaRotuloSelector(
                      rotulo: 'Efectivo lo entrega:',
                      selector: SelectorIron<int?>(
                        valor: responsableSel,
                        tituloPanel: 'Efectivo lo entrega',
                        opciones: [
                          OpcionSelector<int?>(
                              vendedorSel,
                              _personas[vendedorSel] ??
                                  'El vendedor'),
                          if (_miTid != null)
                            OpcionSelector<int?>(
                                _miTid, 'Yo (dueño)'),
                        ],
                        alCambiar: (v) => setD(() =>
                            responsableSel = v ?? responsableSel),
                      ),
                    ),
                ],
                // Delta del panel (S-1): el aviso de «sin pomo
                // propio» se ve TAMBIÉN con la Casa marcada (los
                // selectores se ocultan en Casa, pero el dueño
                // pudo elegir «Yo» antes de marcarla y Cobrar
                // queda deshabilitado por esta causa).
                if (_esDueno &&
                    vendedorSel == _miTid &&
                    titularPomoTid != _miTid &&
                    pomoEfectivo == null)
                  // 1.36 H-B3 (136-724): aviso con ICONO del
                  // sistema, no emoji dentro del texto.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.warning_amber_rounded,
                          size: 18,
                          color: AppColores.errorTexto(context)),
                      const SizedBox(width: AppEspacio.xs),
                      Expanded(
                        child: Text(
                          'Vendes a tu nombre pero no tienes un '
                          'pomo propio de este suplemento.',
                          style: AppTexto.secundario.copyWith(
                              color: AppColores.errorTexto(context)),
                        ),
                      ),
                    ],
                  ),
                // F2B-04: si Cobrar va apagado, su causa va AQUÍ,
                // junto a la acción, con icono (no solo color).
                if (pomoEfectivo == null ||
                    (!esCasa && metodosActivos.isEmpty)) ...[
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.block_rounded,
                          size: 18,
                          color: AppColores.errorTexto(context)),
                      const SizedBox(width: AppEspacio.xs),
                      Expanded(
                        child: Text(
                          pomoEfectivo == null
                              ? 'No hay pomo disponible para vender '
                                  'estas dosis: Cobrar queda bloqueado.'
                              : 'No hay método de cobro activo para '
                                  'esta venta: Cobrar queda bloqueado.',
                          style: AppTexto.secundario.copyWith(
                              color: AppColores.errorTexto(context),
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                if (esCasa)
                  // 20×20 T5 · m063-02: el resumen Casa
                  // también dice cantidad y reparto (era
                  // el único resumen sin las dosis).
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          '$n dosis ($m con agua · ${n - m} sin agua)',
                          style: AppTexto.secundario),
                      const SizedBox(height: 4),
                      const Text('Consumo del dueño · sin cobro',
                          style: AppTexto.cuerpo),
                    ],
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          '$n dosis ($m con agua · ${n - m} sin agua)',
                          style: AppTexto.secundario),
                      const SizedBox(height: 4),
                      Text('Total: ${fmtMonto(total)} CUP',
                          style: AppTexto.subtitulo.copyWith(
                              fontWeight: FontWeight.bold,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ])),
                      Text(
                          'Comisión: ${fmtMonto(comision)} CUP',
                          style: AppTexto.secundario),
                    ],
                  ),
              ],
            ),
            acciones: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                // 1.15 V7: Casa registra sin cobrar (como la venta
                // simple); sin métodos activos y sin Casa, no hay
                // cobro posible.
                // 1.23 S-1: vendiendo el dueño a su nombre, sin
                // pomo propio del suplemento o sin dosis para la
                // mezcla en ese pomo, tampoco hay cobro posible.
                // Delta del panel: la Casa NO se salta esta
                // guarda — la múltiple siempre lleva dosis, y
                // una Casa «a nombre de Yo» desde pomo ajeno sin
                // pomo propio reabría el drenaje de S-1.
                onPressed: (pomoEfectivo != null &&
                        (!_esDueno || topeEfectivo >= 2) &&
                        (esCasa || metodosActivos.isNotEmpty))
                    ? () => Navigator.pop(ctx, true)
                    : null,
                child: Text(esCasa ? 'Registrar' : 'Cobrar'),
              ),
            ],
          );
        },
      ),
    );
    if (ok != true) return;
    // Rectificación de Jc (2026-11-23): igual que la simple,
    // el modo sin cobro es solo el consumo del dueño; al
    // cliente con Cuenta a la Casa se le cobra.
    final esCasa = paraDuenoCasa;
    // T16 (1.20): aviso si este cliente ya recibió una venta
    // de dosis hace pocos minutos (posible repetición de la
    // venta múltiple entera).
    final cidMult = (cliente?['id'] as num?)?.toInt();
    final sigueMult = await confirmarSiPareceDuplicado(
      context,
      tipo: 'venta_servicio',
      coincide: (p) =>
          // Argón Servicios #8 + 1.39 (Argón M3A-08): el
          // predicado puro pareceDuplicadaVentaMultiple —
          // sin cliente no se avisa (grupos «Sin
          // identificar» seguidos son legítimos), SALVO el
          // Consumo Casa del dueño, que no lleva cliente.
          pareceDuplicadaVentaMultiple(p,
              clienteId: cidMult, casa: esCasa),
      descripcion: 'una venta de dosis a este cliente',
    );
    if (!sigueMult) return;
    // 1.23 S-1: el pomo efectivo tras el diálogo — si el dueño
    // vendió a su nombre desde el pomo de un entrenador, es su
    // principal propio del mismo suplemento.
    // Delta del panel: SIN fallback al pomo ajeno — si el
    // propio no existe al confirmar, se aborta con aviso (el
    // diálogo ya deshabilita Cobrar en ese caso; esto es la
    // segunda barrera, también para la Casa).
    final pomoFinal =
        (_esDueno && vendedorSel == _miTid && titularPomoTid != _miTid)
            ? _pomoPrincipalPropio(pomo)
            : pomo;
    if (pomoFinal == null) {
      _aviso(
          'Vendes a tu nombre pero no tienes un pomo propio '
          'de este suplemento: abre uno en Administración o '
          'vende a nombre del titular del pomo',
          error: true);
      return;
    }
    final topeFinal = _esDueno
        ? ((pomoFinal['saldo_local'] as num?)?.toInt() ?? 0)
        : topeDosis;
    try {
      final opUuids = await registrarVentaMultipleServicio(
        pomoId: enteroToleranteServicio(pomoFinal['id']),
        dosisN: n,
        pomosM: m,
        clienteId: (cliente?['id'] as num?)?.toInt(),
        metodo: metodo,
        casa: esCasa,
        beneficiario: paraDuenoCasa ? 'dueno' : null,
        // Argón Servicios #1 + 1.23 S-2: roles como en la venta
        // simple, con los selectores del diálogo (vendedor y
        // responsable del efectivo pueden diferir).
        vendedorEsDueno: _esDueno && vendedorSel == _miTid,
        actorEsDueno: _esDueno,
        vendedorId: _esDueno ? vendedorSel : null,
        responsableEfectivoId:
            _esDueno && !esCasa && metodo == 'efectivo'
                ? responsableSel
                : null,
        topeDosis: topeFinal,
        topePomos: topePomos,
      );
      // 1.28 (M3-B8): «Otra igual» también desde la múltiple.
      if (!_esDueno && !paraDuenoCasa) {
        await _memorizarUltimaVentaServicio(
          forma: {'forma': 'multiple', 'dosis_n': n, 'pomos_m': m},
          metodo: metodo,
          pomoId: enteroToleranteServicio(pomoFinal['id']),
          casa: esCasa,
          vendedorEsDueno: _esDueno && vendedorSel == _miTid,
          vendedorId: _esDueno ? vendedorSel : _miTid,
          responsableEfectivoId:
              _esDueno && !esCasa && metodo == 'efectivo'
                  ? responsableSel
                  : null,
        );
      }
      // 1.35 (UI-02): la venta múltiple guardada se siente.
      Tacto.confirmacion();
      final cobradoEn = ahoraHabana();
      await _cargar();
      _mostrarDeshacer(opUuids, cobradoEn);
    } catch (e) {
      _aviso(_limpio(e), error: true);
    }
  }

  // Argón 1.26 MEDIA: _salida y _revertir comparten la
  // guarda de las ventas — también consultan el espejo
  // antes de abrir su diálogo y un doble toque apilaba
  // dos diálogos (dos mermas o dos reversiones).
  Future<void> _salida() async {
    if (_ventaEnCurso) return;
    _ventaEnCurso = true;
    try {
      await _salidaInterno();
    } finally {
      _ventaEnCurso = false;
    }
  }

  Future<void> _salidaInterno() async {
    // Argón pasada 1 #7: solo el dueño registra salidas sin venta.
    // (Sin tope a la venta múltiple: el pomo ciego usa 999999 por
    // diseño; un tope revelaría el saldo al entrenador.)
    if (!AuthService().isOwner) return;
    final pomo = await _pomoParaVender();
    if (pomo == null) return;
    if (!mounted) return;
    // 1.30 (D3, UI130-15): «Salida sin venta» nace como
    // HojaAccion (era un diálogo de la clase B excluida a
    // propósito de la oleada 7). La hoja es dueña de sus
    // controladores y devuelve lo tecleado ya validado;
    // el registro y sus reglas no cambian.
    final res = await showModalBottomSheet<
        ({String motivo, int dosis, String? nota})>(
      context: context,
      isScrollControlled: true,
      // 20×20 T5 · m084-01: también aquí la hoja valida
      // contra el saldo del pomo elegido para vender.
      builder: (ctx) => HojaSalidaSinVenta(
          esDueno: _esDueno,
          saldoDisponible:
              (pomo['saldo_local'] as num?)?.toInt()),
    );
    if (res == null) return;
    try {
      await registrarSalidaServicio(
        pomoId: enteroToleranteServicio(pomo['id']),
        dosis: res.dosis,
        motivo: res.motivo,
        nota: res.nota,
      );
      // 1.36 H-B3 (136-726): el aviso va DESPUÉS de recargar
      // (antes «Salida registrada» salía antes de _cargar y
      // un aviso de la recarga lo pisaba o quedaba viejo).
      await _cargar();
      if (mounted) _aviso('Salida registrada');
    } catch (e) {
      _aviso(_limpio(e), error: true);
    }
  }

  /// v1.13.0 (Bloque 4, D3 + Híbrido A 1.9.0): Reversión con motivo
  /// OBLIGATORIO + «polvo perdido» + guardarraíl de pomo
  /// desactivado. Deshacer E3 (15 s + synced==0) es otro camino:
  /// este diálogo es solo para cuando ya no cabe Deshacer.
  Future<void> _revertir(Map<String, dynamic> v) async {
    if (_ventaEnCurso) return;
    _ventaEnCurso = true;
    try {
      await _revertirInterno(v);
    } finally {
      _ventaEnCurso = false;
    }
  }

  /// 1.31 (Mejoras · Día): la reversión vive UNA vez en
  /// servicios_detalle.dart y la comparten «Ventas de hoy» y
  /// el Historial (guardarraíles + hoja + op + avisos).
  Future<void> _revertirInterno(Map<String, dynamic> v) async {
    final ok = await revertirVentaServicioUI(context, v,
        esDueno: _esDueno, aviso: _aviso);
    // 20×20 T5 · m064a-01: primero la recarga, luego
    // el éxito.
    if (ok && mounted) {
      await _cargar();
      if (mounted) _aviso('Reverso registrado');
    }
  }

  // ---------------------------------------------------------------
  // Vista
  // ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // 1.31 (Mejoras · hub): la pantalla es el hub «Servicios»
    // con barra de zonas fija — Vender · Día · Inventario ·
    // Análisis según el rol — y cada zona monta las piezas
    // que ya existían, sin perder ninguna capacidad de las
    // 27 tareas. El botón «Administrar» y los enlaces al pie
    // del cuadre desaparecen: Inventario y Análisis SON
    // zonas, y Precios cuelga de Inventario.
    final zonas = _zonasVisibles;
    final zonaEfectiva =
        zonas.any((z) => z.id == _zona) ? _zona : 0;
    return Scaffold(
      appBar: widget.embebida
          ? null
          : appBarIron(
        'Servicios',
        acciones: [
          IconButton(
            tooltip: 'Actualizar',
            icon: _actualizando
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
            onPressed: _actualizando ? null : _actualizar,
          ),
        ],
      ),
      body: _cargando
          // 1.28 (M3-C6): esqueleto espejo de la pantalla (la
          // misma estructura y alturas que el contenido), no
          // un spinner pelado.
          ? const SkeletonServicios()
          : _errorCarga
              ? EstadoError(
                  titulo: 'No se pudieron cargar los servicios',
                  detalle:
                      'Revisa la conexión o vuelve a intentarlo.',
                  onReintentar: _cargar,
                )
              : Column(
                  children: [
                    // 1.50 A8a-15: aviso de ops no contadas.
                    if (_opsIlegibles > 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                            AppEspacio.lg, AppEspacio.md,
                            AppEspacio.lg, 0),
                        child: Text(
                          'Ops no contadas: $_opsIlegibles con '
                          'datos ilegibles o sin fecha — no '
                          'entran en saldos, cuadre ni ventas '
                          'de hoy hasta que se regularicen.',
                          style: AppTexto.metadato
                              .copyWith(color: AppColores.error),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                          AppEspacio.lg,
                          AppEspacio.md,
                          AppEspacio.lg,
                          AppEspacio.sm),
                      child: SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<int>(
                          showSelectedIcon: false,
                          segments: [
                            for (final z in zonas)
                              ButtonSegment(
                                  value: z.id, label: Text(z.nombre)),
                          ],
                          selected: {zonaEfectiva},
                          onSelectionChanged: (sel) =>
                              setState(() => _zona = sel.first),
                        ),
                      ),
                    ),
                    Expanded(
                      child: RefrescoIron(
                        onRefresh: _actualizar,
                        child: switch (zonaEfectiva) {
                          1 => _zonaDia(),
                          2 => const ServiciosAdminScreen(
                              embebida: true),
                          3 => _zonaAnalisis(),
                          _ => _zonaVender(),
                        },
                      ),
                    ),
                  ],
                ),
    );
  }

  /// Zona Vender: MI POMO, los botones de venta y la franja
  /// del día (el cuadre completo y la lista viven en Día).
  Widget _zonaVender() {
    return ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
        _tarjetaPomo(),
        const SizedBox(height: AppEspacio.md),
        _botonesVenta(),
        const SizedBox(height: AppEspacio.md),
        _franjaDelDia(),
      ],
    );
  }

  /// Franja compacta del día en Vender: dosis vendidas y
  /// efectivo neto — SIN saldos de pomos (pomo ciego
  /// también aquí). Tocarla lleva a Día. SL-X2 (G06-5):
  /// la franja conserva SOLO el dato del día; el conteo
  /// de ops pendientes de subir sale de la franja (la
  /// sync se dice una sola vez, en la cabecera). El
  /// resumen puro sigue calculándolo para quien lo
  /// necesite como dato, no como franja.
  Widget _franjaDelDia() {
    // 1.39 (Argón M3A-07a): el resumen corre sobre las
    // ventas visibles para quien mira — el entrenador no
    // suma en su franja el importe de los protegidos.
    final visibles = ventasParaFranjaDelDia(_ventasHoy,
        esDueno: _esDueno, protegidosIds: _protegidosVentasIds);
    final (dosis, efectivo, _) = resumenFranjaDelDia(visibles);
    // F2B-07: la franja no pinta ceros — solo las partes con dato.
    // 20×20 T5 · m064bb-01: el neto se enseña TAMBIÉN
    // negativo — un día de devoluciones puede deber
    // efectivo, y el filtro > 0 lo escondía tras
    // «ventas sin dosis ni efectivo».
    final partes = <String>[
      if (dosis != 0) '$dosis dosis',
      if (efectivo != 0) '${fmtMonto(efectivo)} CUP en efectivo',
    ];
    final texto = visibles.isEmpty
        ? 'Hoy: sin ventas todavía'
        : partes.isEmpty
            ? 'Hoy: ventas sin dosis ni efectivo'
            : 'Hoy: ${partes.join(' · ')}';
    return Tarjeta(
      onTap: () => setState(() {
        _zona = 1;
        _diaVista = 0;
      }),
      child: Row(
        children: [
          Icon(Icons.today_rounded,
              color: AppColores.textoSecundario(context)),
          const SizedBox(width: AppEspacio.sm),
          Expanded(child: Text(texto, style: AppTexto.cuerpo)),
          Icon(Icons.chevron_right_rounded,
              color: AppColores.textoSecundario(context)),
        ],
      ),
    );
  }

  /// Zona Día: segmentos Hoy | Historial. Hoy = el cuadre
  /// (sin los enlaces, que viven en Análisis) + Ventas de
  /// hoy; Historial = el cuerpo del historial embebido.
  Widget _zonaDia() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppEspacio.lg, 0,
              AppEspacio.lg, AppEspacio.sm),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 0, label: Text('Hoy')),
                ButtonSegment(value: 1, label: Text('Historial')),
              ],
              selected: {_diaVista},
              onSelectionChanged: (sel) =>
                  setState(() => _diaVista = sel.first),
            ),
          ),
        ),
        Expanded(
          // 1.36 H-B3 (136-725): Hoy ↔ Historial cruza con
          // AnimatedSwitcher (antes la lista cambiaba al
          // instante, en seco).
          child: AnimatedSwitcher(
            // UI136-07: por la guarda de «Reducir movimiento».
            duration:
                AppMovimiento.resuelta(context, AppMovimiento.media),
            child: KeyedSubtree(
              key: ValueKey('dia-$_diaVista'),
              child: _diaVista == 0
              ? ListView.builder(
                  // 1.49 (A8b-06): construcción perezosa —
                  // antes la lista de ventas de hoy se
                  // construía ENTERA en cada build (Column
                  // eager dentro del ListView).
                  padding: const EdgeInsets.all(AppEspacio.lg),
                  itemCount:
                      _ventasHoy.isEmpty ? 5 : 4 + _ventasHoy.length,
                  itemBuilder: (_, i) {
                    switch (i) {
                      case 0:
                        return _tarjetaCuadre();
                      case 1:
                        return const SizedBox(height: AppEspacio.lg);
                      case 2:
                        return Text('Ventas de hoy',
                            style: AppTexto.titulo);
                      case 3:
                        return const SizedBox(height: AppEspacio.sm);
                      default:
                        if (_ventasHoy.isEmpty) {
                          return const EstadoVacio(
                            sinMarco: true,
                            ilustracion: 'assets/vacio_caja.webp',
                            icono: Icons.receipt_long_rounded,
                            titulo: 'Sin ventas registradas hoy.',
                            subtitulo:
                                'Las ventas de hoy aparecen aquí.',
                          );
                        }
                        return _filaVenta(_ventasHoy[i - 4]);
                    }
                  },
                )
              : ServiciosHistorialCuerpo(
                  esDueno: _esDueno,
                  miTid: _miTid,
                  misPomosIds: {
                    for (final l in _misPomos)
                      if (enteroToleranteONullServicio(l['id']) != null)
                        enteroToleranteServicio(l['id']),
                  },
                  personas: _personas,
                ),
            ),
          ),
        ),
      ],
    );
  }

  /// Zona Análisis: las tarjetas de entrada a Estadísticas
  /// (solo dueño) y Ranking (dueño o permiso), que empujan
  /// las pantallas de siempre, intactas.
  Widget _zonaAnalisis() {
    return ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
        if (_esDueno)
          Tarjeta(
            onTap: () => Navigator.push(
              context,
              RutaIron(
                  builder: (_) => const ServiciosEstadisticasScreen()),
            ).then((_) => _cargar()),
            child: Row(
              children: [
                // 1.33 (diseño): «Estadísticas» no es agua:
                // su badge azul prestado pasa al de marca,
                // como el resto de filas de módulo.
                IconoModuloBadge.naranja(Icons.bar_chart_rounded),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Estadísticas', style: AppTexto.titulo),
                      Text('Ventas, ticket y margen por período',
                          style: AppTexto.secundario),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded,
                    color: AppColores.textoSecundario(context)),
              ],
            ),
          ),
        if (_esDueno) const SizedBox(height: AppEspacio.md),
        if (_esDueno || PermisosEntrenador().canVerRankingServicios)
          Tarjeta(
            // 1.36 H-B3 (136-726): al volver del Ranking se
            // recarga, como ya hacía Estadísticas.
            onTap: () => Navigator.push(
              context,
              RutaIron(builder: (_) => const RankingServiciosScreen()),
            ).then((_) => _cargar()),
            child: Row(
              children: [
                const IconoModuloBadge(
                  icono: Icons.emoji_events_rounded,
                  // Pasada (Argón): tokens de la familia
                  // ámbar de la casa, no Colors.amber crudo
                  // (el mismo trío del badge de arqueo).
                  tinte: AppColores.alerta,
                  iconoOscuro: AppColores.ambarTactico,
                  iconoClaro: AppColores.ambarTierra,
                ),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Ranking', style: AppTexto.titulo),
                      Text('Quién vende más en el período',
                          style: AppTexto.secundario),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded,
                    color: AppColores.textoSecundario(context)),
              ],
            ),
          ),
      ],
    );
  }

  // Rediseño opción A: etiqueta pequeña del encabezado del pomo.
  // Misma semántica que el título viejo (rol + principal + titular).
  String _etiquetaPomo(Map<String, dynamic>? pomo) {
    if (pomo == null) return 'SIN POMO ACTIVO';
    if (!_esDueno || pomo['titular_tid'] == _miTid) return 'MI POMO';
    if ((pomo['es_principal'] as num?)?.toInt() == 1) {
      return 'POMO PRINCIPAL';
    }
    return 'POMO DE ${(pomo['titular_nombre'] ?? '').toString().toUpperCase()}';
  }

  // 1.15 (decisión Jc 2026-10-26): salida sin venta SOLO dueño,
  // sin importar el motivo. El servidor rechaza además
  // (OPS_SOLO_ADMIN + _require_owner). Compacta, arriba a la derecha.
  /// G06-10 (desbloqueo lote 141): hay salidas sin venta
  /// QUE CONTAR en el pomo visible — el desglose cargado
  /// corresponde a ese pomo y su conteo de salidas (espejo
  /// + cola, el mismo de «Salidas: N» del pie) es > 0.
  /// Sin salidas, el botón no se dibuja en esta tarjeta
  /// (regla de cero); registrar una sigue alcanzable
  /// siempre desde Inventario (ServiciosAdmin).
  bool _haySalidasQueContar(Map<String, dynamic>? pomo) {
    if (pomo == null) return false;
    final pid = (pomo['id'] as num?)?.toInt();
    if (pid == null || _desglosePomoId != pid) return false;
    return _desgloseDe(pomo).salidas > 0;
  }

  Widget _botonSalidaCompacto() {
    return TextButton.icon(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: AppEspacio.sm),
        // 1.30 (Oleada D6, UI130-22): objetivo táctil de
        // 48 dp, sin shrinkWrap (antes 40 encogido).
        minimumSize: const Size(0, 48),
      ),
      onPressed: _salida,
      icon: const Icon(Icons.outbox_rounded, size: 18),
      label: const Text('Salida sin venta'),
    );
  }

  Widget _tarjetaPomo() {
    final pomo = _pomoActual;
    return Tarjeta(
      padding: const EdgeInsets.all(AppEspacio.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Nivel 1 — encabezado. Con más de un pomo, el encabezado
          // entero es el selector de ancho completo; con uno solo,
          // fila limpia (insignia + etiqueta pequeña + nombre).
          if (_misPomos.length > 1)
            Row(
              children: [
                Text(_etiquetaPomo(pomo),
                    style:
                        AppTexto.metadato),
                const Spacer(),
                if (pomo != null && _esDueno && _haySalidasQueContar(pomo))
                  _botonSalidaCompacto(),
              ],
            ),
          if (_misPomos.length > 1)
            SelectorIron<int?>(
              valor: _pomoSel,
              tituloPanel: 'Pomo',
              opciones: [
                for (final l in _misPomos)
                  OpcionSelector<int?>(
                    enteroToleranteServicio(l['id']),
                    // Ítem 6 (pomo ciego): el entrenador NO ve
                    // saldos; el dueño ve producto, titular y saldo.
                    _esDueno
                        ? '${l['producto_nombre'] ?? 'Pomo'} · '
                            '${(l['es_principal'] as num?)?.toInt() == 1 ? 'Principal' : l['titular_nombre']} '
                            '(${l['saldo_local']})'
                        : '${l['producto_nombre'] ?? 'Pomo'}',
                  ),
              ],
              // 10/25: al cambiar de pomo, el desglose se trae
              // de nuevo para ese pomo.
              alCambiar: (v) {
                setState(() => _pomoSel = v);
                _cargarDesglose();
                _cargarEstadoRelleno();
              },
            )
          else
            Row(
              children: [
                // 1.25 T95: el pomo con cara — la foto
                // del producto manda; sin foto conocida,
                // la insignia de siempre.
                // Autoauditoría 1.25 ronda 2: la foto
                // del pomo es SOLO del dueño (diseño
                // T95), igual que el medidor.
                if (_esDueno &&
                    pomo != null &&
                    _supPorId[
                            (pomo['suplemento_id'] as num?)
                                ?.toInt()] !=
                        null)
                  _FotoPomoServicios(
                      sup: _supPorId[
                          (pomo['suplemento_id'] as num?)
                              ?.toInt()]!)
                else
                  IconoModuloBadge.naranja(
                      Icons.local_drink_rounded),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_etiquetaPomo(pomo),
                          style: AppTexto.metadato),
                      Text(
                        pomo == null
                            ? 'Sin pomo activo'
                            : '${pomo['producto_nombre'] ?? 'Servicio'}',
                        style: AppTexto.tituloPagina,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (pomo != null && _esDueno && _haySalidasQueContar(pomo))
                  _botonSalidaCompacto(),
              ],
            ),
          const SizedBox(height: 8),
          // Nivel 2 — jerarquía 1.18 (Jc 2026-10-29): el saldo
          // en número grande, el resto en fila secundaria.
          // Ítem 6: el saldo del pomo solo lo ve el dueño; al
          // entrenador solo el agua común (pomo ciego).
          if (pomo == null)
            // 1.28 (M3-C6): el vacío con SALIDA: el dueño salta
            // directo a abrir el bote, sin callejón de texto.
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _esDueno
                      ? 'Abre un bote en Administración para tener principal.'
                      : 'Pide al dueño que te rellene un pomo.',
                  style: AppTexto.cuerpo,
                ),
                if (_esDueno) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.science_rounded, size: 18),
                    label: const Text('Abrir administración'),
                    onPressed: () => Navigator.push(
                      context,
                      RutaIron(
                          builder: (_) =>
                              const ServiciosAdminScreen()),
                    ).then((_) => _cargar()),
                  ),
                ],
              ],
            )
          else if (_esDueno)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${pomo['saldo_local']} dosis',
                    style: AppTexto.metrica),
                // 1.25 T95: el medidor del pomo (saldo
                // sobre asignadas), SOLO para el dueño:
                // el entrenador sigue sin ver su cifra
                // (pomo ciego intacto).
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius:
                      BorderRadius.circular(AppRadio.sm),
                  child: LinearProgressIndicator(
                    value: fraccionSaldoPomo(
                      saldo: (pomo['saldo_local'] as num?)?.toInt(),
                      asignadas:
                          (pomo['dosis_asignadas'] as num?)
                              ?.toInt(),
                    ),
                    minHeight: 8,
                    // 1.28 (M3-C4): la barra se tiñe por el
                    // nivel de autonomía al ritmo actual
                    // (verde holgada · ámbar justa · rojo
                    // crítica); sin ritmo computable queda la
                    // naranja de siempre. Rama SOLO del dueño.
                    color: switch (_nivelSel) {
                      'critica' => AppColores.error,
                      'justa' => AppColores.alerta,
                      'holgada' => AppColores.exito,
                      _ => AppColores.naranja,
                    },
                    backgroundColor:
                        AppColores.naranja.withValues(alpha: 0.12),
                  ),
                ),
                const SizedBox(height: 4),
                // 1.28 (M3-C4): los días que el pomo aguanta
                // al ritmo de venta de los últimos 30 días.
                if (_autonomiaSelDias != null)
                  Text(
                    'Al ritmo actual: ~$_autonomiaSelDias días',
                    style: AppTexto.metadato,
                  ),
                Text('Agua común: ${_agua.saldo} pomos',
                    style: AppTexto.secundario),
              ],
            )
          else
            Text('Agua común: ${_agua.saldo} pomos',
                style: AppTexto.secundario),
          // v1.13.0 (Bloque 4): desglose del pomo para el dueño
          // (asignadas − repartidas − ventas − salidas, espejo).
          // Al pie, tras un divisor, como micro-datos.
          if (pomo != null && _esDueno)
            Builder(builder: (ctx) {
              final pid = (pomo['id'] as num?)?.toInt();
              // 10/25: solo se muestra si el desglose cargado
              // corresponde al pomo seleccionado (si cambió hace
              // un instante y la carga va en camino, no se pinta
              // un desglose viejo de otro pomo).
              if (_desglosePomoId != pid) {
                return const SizedBox.shrink();
              }
              final d = _desgloseDe(pomo);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Divider(height: 24),
                  Text(
                    'Asignadas: ${d.asignadas} · '
                    'Repartidas: ${d.repartidas} · '
                    'Vendidas: ${d.ventas} · Salidas: ${d.salidas}',
                    style:
                        AppTexto.metadato,
                  ),
                ],
              );
            }),
          // 1.31 (Mejoras · hub, Fase C*): pedir relleno NO
          // espera a que el pomo esté por agotarse — la acción
          // (o el estado «ya pediste») vive SIEMPRE en la
          // tarjeta del entrenador. 1.32 (Momento 2D): su
          // visibilidad ya NO depende del nivel del pomo ni
          // de la banda: que la acción aparezca y desaparezca
          // con el saldo delataría el umbral (pomo ciego).
          // El predicado es accionRellenoEntrenadorVisible.
          if (pomo != null &&
              accionRellenoEntrenadorVisible(esDueno: _esDueno))
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.sm),
              child: _rellenoPedidoSel
                  ? Row(
                      children: [
                        Icon(Icons.check_circle_rounded,
                            size: 18, color: AppColores.exito),
                        const SizedBox(width: AppEspacio.xs),
                        Expanded(
                          child: Text(
                              'Ya pediste relleno · esperando al dueño',
                              style: AppTexto.cuerpo),
                        ),
                      ],
                    )
                  : Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.tonal(
                        // 1.37 (HOME-D2): tonal de verdad.
                        style: AppTema.estiloBotonTonal(context),
                        onPressed: _pidiendoRelleno
                            ? null
                            : () => _pedirRelleno(pomo),
                        child: const Text('Pedir relleno'),
                      ),
                    ),
            ),
          // v1.12.0 (C6): aviso de pomo por agotarse (< 5, umbral
          // fijo de Jc). NUNCA bloquea la venta, solo advierte.
          // Banda ámbar SOLO del dueño — 1.32 (Momento 2D de
          // Argón): hasta la 1.31 la banda también se pintaba
          // en el teléfono del entrenador («Te quedan pocas
          // dosis»), y eso le dejaba inferir que su pomo cruzó
          // el umbral: el Momento 2D la retira de su vista por
          // completo (la alerta vive en Por Decidir y en el
          // Inventario del dueño). Su «Pedir relleno» es la
          // acción ciega permanente de arriba. El predicado
          // es bandaPocasDosisVisible (bloque3, blindado por
          // test).
          // 1.50 A8b-21: saldo sin confirmar NO afirma
          // «sobra» (antes ?? 999 escondía la banda): sin
          // saldo legible la banda no se pinta ni se niega.
          if (pomo != null &&
              (pomo['saldo_local'] as num?)?.toInt() != null &&
              bandaPocasDosisVisible(
                  esDueno: _esDueno,
                  saldo: (pomo['saldo_local'] as num).toInt()))
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.sm),
              child: Container(
                padding: const EdgeInsets.all(AppEspacio.sm),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadio.sm),
                  color: AppColores.alerta
                      .withValues(alpha: 0.15),
                ),
                child: Row(
                  children: [
                    Icon(Icons.warning_amber_rounded,
                        size: 18,
                        color: AppColores.alertaTexto(context)),
                    const SizedBox(width: AppEspacio.xs),
                    Expanded(
                      child: Text(
                        'Quedan pocas dosis en este pomo (menos de 5).',
                        // Pasada (Argón): el texto va en el token
                        // RESUELTO por tema, no en alertaOscuro
                        // fijo (en oscuro era ilegible sobre su
                        // propio tinte).
                        // 1.36 H-B3 (136-724): con icono del
                        // sistema en vez del «⚠» en el texto.
                        style: AppTexto.cuerpo.copyWith(
                            color: AppColores.alertaTexto(context),
                            fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 1.29 (Oleada 4, FB-09): ¿tengo una petición de relleno
  /// viva para el suplemento del pomo seleccionado? Solo
  /// aplica al entrenador (el dueño rellena, no pide).
  Future<void> _cargarEstadoRelleno() async {
    if (_esDueno) return;
    final pomo = _pomoActual;
    final supId = (pomo?['suplemento_id'] as num?)?.toInt();
    if (supId == null) {
      if (mounted && _rellenoPedidoSel) {
        setState(() => _rellenoPedidoSel = false);
      }
      return;
    }
    // 1.50 A8b-17: fallo de BD visible en bitácora y aviso,
    // no toque mudo.
    bool pedida;
    try {
      pedida = await SolicitudesRellenoService.instance
          .tengoPendientePara(supId);
    } catch (e) {
      AppLog.error('servicios', 'estado_relleno_fallo', d: '$e');
      _aviso('No se pudo comprobar tu petición de relleno.',
          error: true);
      return;
    }
    // 1.36 H-C2 (136-722): si el pomo cambió mientras la
    // respuesta venía, esta ya no describe al pomo actual:
    // se descarta en vez de pintar el estado de otro pomo.
    final supActual = (_pomoActual?['suplemento_id'] as num?)?.toInt();
    if (!mounted || supActual != supId) return;
    setState(() => _rellenoPedidoSel = pedida);
  }

  /// 1.29 (Oleada 4, FB-09): pedir relleno del pomo
  /// seleccionado. Pedir NO mueve dosis; el feedback es
  /// inmediato y el error se enseña (nunca silencio).
  /// 1.39 (G-D-01): ya no se lee ni se envía el saldo local
  /// — el teléfono del entrenador ya no lo conoce (la vista
  /// del servidor recorta los contadores de su pomo); el
  /// servidor calcula el saldo al aplicar la petición.
  Future<void> _pedirRelleno(Map<String, dynamic> pomo) async {
    if (_pidiendoRelleno) return;
    // 1.44 (GES-07): la bandera se pone ANTES de la hoja de
    // confirmación — antes solo se ponía al confirmar y un
    // doble toque abría dos hojas (el servicio deduplica,
    // pero la pantalla no debe apilar la pregunta).
    setState(() => _pidiendoRelleno = true);
    // 1.50 A8b-25: la bandera se libera en finally — si la
    // hoja lanzaba, el botón «Pedir relleno» moría la sesión.
    try {
      await _pedirRellenoInterno(pomo);
    } finally {
      if (mounted && _pidiendoRelleno) {
        setState(() => _pidiendoRelleno = false);
      }
    }
  }

  Future<void> _pedirRellenoInterno(Map<String, dynamic> pomo) async {
    final supId = (pomo['suplemento_id'] as num?)?.toInt();
    if (supId == null) {
      setState(() => _pidiendoRelleno = false);
      // 1.36 H-B3 (136-726): sin suplemento el toque ya no
      // muere en silencio: se avisa el porqué.
      _aviso(
          'A este pomo le falta información para pedir el relleno.',
          error: true);
      return;
    }
    // 1.30 (D3, UI130-15): pedir relleno pasa a confirmarse
    // en una HojaAccion (antes era acción directa al toque).
    // Yunque B (YB-SER-02): la hoja NO enseña el saldo —
    // pintar «Saldo actual del pomo: 3 dosis» rompía la
    // regla dura de Jc: el entrenador no ve cuántas dosis
    // tiene su pomo. Desde la 1.39 (G-D-01) la ceguera es
    // de datos, no solo de pantalla: el saldo ni siquiera
    // viaja en la petición; el servidor lo calcula al
    // aplicarla.
    final confirma = await showHojaIron<bool>(
      context,
      titulo: 'Pedir relleno',
      icono: Icons.inventory_2_rounded,
      cuerpo: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
              'Se avisará al dueño de que este pomo necesita '
              'relleno. Él prepara las dosis y te las entrega.'),
        ],
      ),
      pie: Builder(
        builder: (ctxHoja) => Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop(ctxHoja, false),
                child: const Text('Cancelar'),
              ),
            ),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: BotonPrimario(
                texto: 'Enviar pedido',
                icono: Icons.send_rounded,
                onPressed: () => Navigator.pop(ctxHoja, true),
              ),
            ),
          ],
        ),
      ),
    );
    if (confirma != true || !mounted) {
      if (mounted) setState(() => _pidiendoRelleno = false);
      return;
    }
    try {
      await SolicitudesRellenoService.instance
          .pedir(suplementoId: supId);
      if (!mounted) return;
      setState(() {
        _pidiendoRelleno = false;
        _rellenoPedidoSel = true;
      });
      // SL-7 (G06-7): el éxito va por el aviso de la casa,
      // como ya iba el error de este mismo flujo.
      _aviso('Pedido enviado al dueño');
    } catch (e) {
      if (!mounted) return;
      setState(() => _pidiendoRelleno = false);
      AppLog.error('servicios', 'pedir_relleno_fallo', d: '$e');
      mostrarSnack(context, 'No se pudo pedir el relleno: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
    }
  }

  Widget _botonesVenta() {
    if (_precios == null) return const SizedBox.shrink();
    // Ítem 7: la etiqueta muestra el precio del primer método
    // habilitado del producto (el que el formulario preselecciona).
    // 1.39 (Argón M3A-03c): el precio del botón es el del
    // primer método activo CON precio (helper puro
    // precioBotonVentaServicio), no el del primer método
    // activo a secas.
    double precioDe(String tipo) =>
        precioBotonVentaServicio(_ajustes, tipo);
    // 1.40 (ADJ-SISG-05): los 3 botones de venta los
    // pinta FilaAccionesVenta (componentes.dart) — suelo
    // de 48 dp sin densidad compacta, etiqueta corta y
    // apilado cuando no caben; el parche de la 1.18 #1
    // (padding reducido + VisualDensity.compact) muere
    // aquí. En esta pantalla solo se resuelve el ESTADO
    // de cada botón, como siempre.
    AccionVenta accionDe(String tipo, String etiqueta,
        {String? etiquetaCorta,
        required IconData icono,
        required Color color,
        bool neutro = false,
        Gradient? degradado,
        Widget? iconoWidget}) {
      // v1.13.0 (Bloque 4, Argón ajuste 1): bloqueo
      // SEPARADO dosis vs pomos (nunca un interruptor
      // único) + motivo visible bajo el botón apagado.
      // El entrenador sigue ciego al saldo del pomo
      // (ítem 6 de la 1.9.0): solo se le bloquea por
      // falta de pomo o de pomos (el agua común sí la ve).
      final precio = precioDe(tipo);
      final est = estadoBotonVentaServicio(
        tipo: tipo,
        tienePomo: _pomoActual != null,
        dosisRestantes:
            (_pomoActual?['saldo_local'] as num?)?.toInt() ?? 0,
        pomos: _agua.saldo,
        esDueno: _esDueno,
        precio: precio,
      );
      return AccionVenta(
        etiqueta: etiqueta,
        etiquetaCorta: etiquetaCorta,
        // 1.36 H-B3 (136-723): «sin precio» para
        // CUALQUIER tipo con precio <= 0 (antes solo el
        // agua; una dosis a 0 se leía como precio válido).
        // F3B-10 (1.48): el precio se ve ANTES de tocar —
        // y se dice por unidad (por dosis / por pomo), no
        // como una cifra suelta.
        subtexto: precio <= 0
            ? 'sin precio'
            : tipo == 'agua_suelta'
                ? '${fmtMonto(precio)} CUP por pomo'
                : '${fmtMonto(precio)} CUP por dosis',
        icono: icono,
        iconoWidget: iconoWidget,
        color: color,
        degradado: degradado,
        neutro: neutro,
        habilitado: est.habilitado,
        motivo: est.motivo,
        onPressed: () => _vender(tipo),
      );
    }

    // Rediseño 1.18 (Jc 2026-10-29): 3 botones iguales en una
    // fila (Dosis, Dosis + agua, Solo agua) + Venta múltiple a
    // lo ancho debajo como secundaria. Precios, estados, motivos
    // y flujos (_vender, _ventaMultiple) intactos.
    // 1.19 (Jc 2026-10-30): Dosis sigue naranja; Solo agua azul
    // (se lee al instante como agua); Dosis + agua degradado
    // naranja-azul, mezcla de ambos.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilaAccionesVenta(
          acciones: [
            accionDe('dosis_sin_agua', 'Dosis',
                icono: Icons.bolt_rounded,
                color: AppColores.naranja,
                // 1.29 (Oleada 4, D-10): la dosis deja el
                // rayo genérico por el icono propio de la
                // casa (≥ 22 px, suelo del componente).
                iconoWidget: const IconoDosis(
                  tamano: 24,
                  // 1.36 H-B3 (136-723): sobre el naranja,
                  // el token de marca (como el texto).
                  color: AppColores.sobreMarca,
                )),
            accionDe('dosis_con_agua', 'Dosis con agua',
                etiquetaCorta: 'Dosis+agua',
                icono: Icons.water_drop_rounded,
                color: AppColores.naranja,
                degradado: AppColores.gradienteDosisAgua),
            accionDe('agua_suelta', 'Agua',
                icono: Icons.local_drink_rounded,
                color: AppColores.azulAgua),
          ],
        ),
        const SizedBox(height: AppEspacio.sm),
        // 1.36 H-B3 (136-726): la venta múltiple se PREVALIDA
        // aquí — sin ningún método con precio fijado no se
        // abre (antes el fallo se descubría recién al cobrar).
        Builder(builder: (context) {
          // 1.39 (Argón M3A-03c): la venta múltiple solo
          // vende dosis — el agua suelta con precio ya no
          // la habilita sola.
          final hayConPrecio = [
            'dosis_sin_agua',
            'dosis_con_agua',
          ].any((t) =>
              primerMetodoServicioActivo(_ajustes, t) != null &&
              precioDe(t) > 0);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(vertical: AppEspacio.lg),
                ),
                // 20×20 T5 · m068-02: para el dueño el
                // botón mira el MISMO saldo que bloquea
                // a Dosis/Dosis+agua: con menos de 2
                // dosis no hay múltiple que abrir (antes
                // se habilitaba y el aviso llegaba tras
                // elegir pomo).
                onPressed: (_pomoActual == null ||
                        !hayConPrecio ||
                        (_esDueno &&
                            (((_pomoActual?['saldo_local']
                                        as num?)
                                    ?.toInt() ??
                                0) <
                            2)))
                    ? null
                    : _ventaMultiple,
                icon: const Icon(Icons.library_add_rounded, size: 20),
                label: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Venta múltiple',
                        style: AppTexto.secundario
                            .copyWith(fontWeight: FontWeight.bold)),
                    Text('Varias dosis', style: AppTexto.metadato),
                  ],
                ),
              ),
              if (_pomoActual != null && !hayConPrecio)
                Padding(
                  padding: const EdgeInsets.only(top: AppEspacio.xs),
                  child: Text(
                    'Fija al menos un precio para vender.',
                    style: AppTexto.secundario,
                    textAlign: TextAlign.center,
                  ),
                ),
            ],
          );
        }),
      ],
    );
  }

  /// 1.49 (A8b-13): el parámetro `conEnlaces` desaparece —
  /// su único llamador pasaba siempre `false` (los enlaces a
  /// Estadísticas/Ranking viven en Análisis desde la 1.31),
  /// así que la rama de enlaces era código muerto.
  Widget _tarjetaCuadre() {
    // 9/25: el dueño alterna entre su cuadre personal y el del gym.
    // F2B-07 (038-07 ALTA): si «Mía» está vacía pero «Gym» tiene
    // datos, el segmento existe igual y se pinta el cuadre del gym
    // (antes el return temprano dejaba esos datos inaccesibles).
    if (_cuadre.isEmpty && _cuadreGym.isEmpty) {
      return const SizedBox.shrink();
    }
    final esGym = (_vistaCuadre == 'gym' || _cuadre.isEmpty) &&
        _cuadreGym.isNotEmpty;
    final c = esGym ? _cuadreGym : _cuadre;
    if (c.isEmpty) return const SizedBox.shrink();
    // 1.36 H-B3 (136-721): con el segmento Gym elegido y el
    // cuadre del gym SIN datos, antes se pintaba en silencio
    // el cuadre «Mía» bajo el segmento Gym. Ahora la tarjeta
    // lo dice con el vacío de la casa.
    if (_esDueno &&
        _vistaCuadre == 'gym' &&
        _cuadreGym.isEmpty &&
        _cuadre.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'mia', label: Text('Mía')),
              ButtonSegment(value: 'gym', label: Text('Gym')),
            ],
            selected: {_vistaCuadre},
            onSelectionChanged: (s) =>
                setState(() => _vistaCuadre = s.first),
          ),
          const SizedBox(height: 8),
          const Tarjeta(
            child: EstadoVacio(
              icono: Icons.storefront_rounded,
              titulo: 'Sin datos del gym hoy',
              subtitulo: 'El cuadre general del gym no tiene '
                  'movimientos hoy.',
            ),
          ),
        ],
      );
    }
    // 1.36 H-B3 (136-721): el detalle usa las MISMAS
    // variables normalizadas que el total (antes pintaba las
    // claves crudas y podía mostrar «null»).
    final dosisSin = (c['dosis_sin_agua'] as num?)?.toInt() ?? 0;
    final dosisCon = (c['dosis_con_agua'] as num?)?.toInt() ?? 0;
    final aguaSuelta = (c['agua_suelta'] as num?)?.toInt() ?? 0;
    final casaN = (c['casa'] as num?)?.toInt() ?? 0;
    final dosis = dosisSin + dosisCon;
    // 1.50 A8b-21: la comisión se lee ESTRICTA (antes un
    // cast `as double?` reventaba con un int y un ausente
    // se afirmaba como 0): sin confirmar se dice, no se
    // supone.
    final comision = montoEstrictoServicio(c['comision']);
    // F3B-10: las partes visibles del conteo, una sola vez.
    final partes = partesVisiblesCuadre(
        dosis: dosis, agua: aguaSuelta, casa: casaN);
    final tarjeta = Tarjeta(
      padding: const EdgeInsets.all(AppEspacio.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Cuadre de hoy',
                    style: AppTexto.titulo),
              ),
              if (comision == null)
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    color: AppColores.alerta.withValues(alpha: 0.15),
                  ),
                  child: Text('Comisión sin confirmar',
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.alertaTexto(context))),
                )
              else if (comision != 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    color:
                        AppColores.exito.withValues(alpha: 0.15),
                  ),
                  child: Text(
                    esGym
                        ? 'Comisiones: ${fmtMonto(comision!)} CUP'
                        : 'Tu comisión: ${fmtMonto(comision!)} CUP',
                    style: AppTexto.subtitulo.copyWith(
                        color: AppColores.exitoTexto(context),
                        fontWeight: FontWeight.bold,
                        fontFeatures: const [
                          FontFeature.tabularFigures()
                        ]),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          // F3B-10 (1.48): el cuadre de la vista visible
          // manda como MINI-HÉROE — su total (efectivo +
          // transferencia de ESTA vista) antes del desglose
          // por método, que baja un escalón.
          Text('Total de hoy', style: AppTexto.secundario),
          Text('${fmtMonto(totalHeroeCuadre(c))} CUP',
              style: AppTexto.metrica.copyWith(
                  fontFeatures: const [
                    FontFeature.tabularFigures()
                  ])),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        etiquetaEfectivoCuadre(
                            esDueno: _esDueno, vistaGym: esGym),
                        style: AppTexto.secundario),
                    Text('${fmtMonto(c['efectivo'])} CUP',
                        style: AppTexto.titulo),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Transferencia',
                        style: AppTexto.secundario),
                    Text('${fmtMonto(c['transferencia'])} CUP',
                        style: AppTexto.titulo),
                  ],
                ),
              ),
            ],
          ),
          // F3B-10: las partes del conteo (Servicios/Agua/
          // Casa) solo se pintan si son > 0 — la fila entera
          // desaparece si ninguna aporta (sustituye a la
          // regla UI136-09 de «Dosis hoy siempre»).
          if (partes.servicios || partes.agua || partes.casa) ...[
          const Divider(height: 24),
          Row(
            children: [
              if (partes.servicios)
              Expanded(
                child: Column(
                  children: [
                    Icon(Icons.bolt_rounded, size: 20, color: AppColores.textoSecundario(context)),
                    Text('$dosis',
                        style: AppTexto.titulo),
                    Text('Dosis hoy',
                        style: AppTexto.metadato),
                    // F2B-07: sin ceros parciales en el desglose.
                    if (dosisSin > 0 || dosisCon > 0)
                      Text(
                          [
                            if (dosisSin > 0) '$dosisSin sin agua',
                            if (dosisCon > 0) '$dosisCon con agua',
                          ].join(' · '),
                          style: AppTexto.metadato),
                  ],
                ),
              ),
              if (partes.agua)
                Expanded(
                  child: Column(
                    children: [
                      Icon(Icons.local_drink_rounded, size: 20, color: AppColores.textoSecundario(context)),
                      Text('$aguaSuelta',
                          style: AppTexto.titulo),
                      Text('Pomos sueltos',
                          style: AppTexto.metadato),
                    ],
                  ),
                ),
              if (partes.casa)
                Expanded(
                  child: Column(
                    children: [
                      Icon(Icons.home_rounded, size: 20, color: AppColores.textoSecundario(context)),
                      Text('$casaN',
                          style: AppTexto.titulo),
                      Text('Cuenta Casa',
                          style: AppTexto.metadato),
                    ],
                  ),
                ),
            ],
          ),
          ],
          // UI136-02: fuera el sello «incluye N por
          // sincronizar» del cuadre — el estado de sync se
          // dice una sola vez, en el marco (Regla 6). Las
          // cifras del cuadre siguen componiendo espejo +
          // cola, como siempre.
          // (A8b-13: la fila de enlaces a Estadísticas/Ranking
          // que vivía aquí era inalcanzable — su único llamador
          // la apagaba siempre; esos destinos viven en
          // Análisis desde la 1.31.)
        ],
      ),
    );
    if (!_esDueno) return tarjeta;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'mia', label: Text('Mía')),
            ButtonSegment(value: 'gym', label: Text('Gym')),
          ],
          // F2B-07: el segmento dice la vista REAL pintada.
          selected: {esGym ? 'gym' : _vistaCuadre},
          onSelectionChanged: (s) =>
              setState(() => _vistaCuadre = s.first),
        ),
        const SizedBox(height: 8),
        tarjeta,
      ],
    );
  }

  Widget _filaVenta(Map<String, dynamic> v) {
    final esReverso = (v['reverso_de'] as num?) != null;
    final yaReversada =
        _reversadas.contains((v['id'] as num?)?.toInt());
    // (1.36 H-A2 136-719) casa tolerante: el espejo puede traer
    // true/'1' y el cast a num dejaba la venta de Casa como
    // normal (icono, insignia y atenuado equivocados).
    final esCasa = esCasaTolerante(v['casa']);
    // 1.28 (M3-C5): la fila en cola (aún solo en este
    // teléfono) y los estados con su chip: la lista deja de
    // mezclar en silencio lo firme con lo pendiente.
    final enCola = v['en_cola'] == true;
    // X4-04 (Y4): venta a cliente protegido vista por un
    // no-dueño: nombre e importe enmascarados (y sin
    // insignia, que lleva la comisión, ni botón de revertir:
    // su hoja enseña el importe).
    final protegida = !_esDueno &&
        _protegidosVentasIds
            .contains(parseIdClienteServicio(v['cliente_id']));
    final atenuada = esReverso || yaReversada;
    final monto = ((v['precio_unitario'] as num?)?.toDouble() ?? 0) *
        ((v['cantidad'] as num?)?.toDouble() ?? 0);
    // 1.31 (Mejoras · nombres únicos): «Dosis», «Dosis con
    // agua», «Agua ×N» — etiquetaTipoServicio manda.
    final tipoTxt = '${v['tipo']}' == 'agua_suelta'
        ? 'Agua ×${v['cantidad']}'
        : etiquetaTipoServicio('${v['tipo']}');
    // Ítem 8 (trazabilidad para el entrenador): si la venta salió
    // de MI lote pero el vendedor fue otro (el dueño), se dice con
    // su insignia; si el dueño la registró a MI nombre, también.
    final vendTid = LocalDb.normalizarTelegramId(v['vendedor_id']);
    final regTid = LocalDb.normalizarTelegramId(v['registrado_por']);
    // (136-719) pomo_id NO nulo antes de comparar: con ambos
    // nulos, una venta sin pomo se pintaba «de mi pomo».
    final pomoVentaId = (v['pomo_id'] as num?)?.toInt();
    final pomoEsMio = pomoVentaId != null &&
        _misPomos.any((l) => (l['id'] as num?)?.toInt() == pomoVentaId);
    String? insignia;
    if (!_esDueno &&
        !protegida &&
        !esReverso &&
        !esCasa &&
        vendTid != null) {
      if (pomoEsMio && vendTid != _miTid) {
        final respTid = LocalDb.normalizarTelegramId(
            v['responsable_efectivo_id']);
        // 1.28 (M3-A9): la comisión de la insignia cae a
        // unitaria × cantidad cuando la columna agregada
        // falta, como ya hacían la ficha y el diálogo de
        // reversión. Antes la fila pintaba «Comisión: 0 CUP»
        // en ventas cuya comisión SÍ existía por la otra vía.
        final comInsignia =
            (v['comision_monto'] as num?)?.toDouble() ??
                ((v['comision_unitaria'] as num?)?.toDouble() ?? 0) *
                    ((v['cantidad'] as num?)?.toInt() ?? 0);
        insignia = 'Vendida por el dueño de tu pomo · '
            'Comisión: ${fmtMonto(comInsignia)} CUP · '
            'Efectivo: ${v['metodo'] == 'transferencia' ? '—' : (respTid == _miTid ? 'Tú' : 'Dueño')}';
      } else if (vendTid == _miTid && regTid != _miTid) {
        insignia = 'Registrada por el dueño a tu nombre';
      }
    }
    final tarjeta = Padding(padding: const EdgeInsets.only(bottom: AppEspacio.sm), child: Tarjeta(padding: EdgeInsets.zero, child: ListTile(
        onTap: () => _detalleVenta(v),
        leading: Icon(
          esReverso
              ? Icons.undo_rounded
              : esCasa
                  ? Icons.star_rounded
                  : Icons.bolt_rounded,
          color: esReverso
              ? AppColores.error
              : esCasa
                  ? AppColores.alerta
                  : AppColores.naranja,
        ),
        // 1.28 (M3-C5): el título lleva los chips de estado —
        // el método ya viaja en el subtítulo y la Casa con su
        // estrella; aquí va el estado que antes no se veía:
        // revertida. SL-X2 (G06-5): el chip de sync por
        // fila SALE — la sync se dice UNA sola vez (el
        // icono de cabecera), no en cada venta.
        title: Row(
          children: [
            Flexible(
              child: Text(esReverso ? 'Reverso · $tipoTxt' : tipoTxt,
                  overflow: TextOverflow.ellipsis),
            ),
            if (yaReversada && !esReverso) ...[
              const SizedBox(width: 6),
              const ChipEstado.semantico(
                texto: 'Revertida',
                significado: SignificadoChip.error,
                icono: Icons.undo_rounded,
              ),
            ],
            // 1.36 H-B3 (136-724): el reverso también lleva su
            // chip (antes solo lo marcaba el icono).
            // P-GES-52: la palabra del reverso es «Devuelto»
            // (el dinero volvió), no el nombre interno.
            if (esReverso) ...[
              const SizedBox(width: 6),
              const ChipEstado.semantico(
                texto: 'Devuelto',
                significado: SignificadoChip.error,
                icono: Icons.undo_rounded,
              ),
            ],
            // P-GES-52: la fila aún solo en este teléfono lo
            // dice en la propia fila (la franja del día lo
            // cuenta, pero la fila suelta no se distinguía).
            if (enCola) ...[
              const SizedBox(width: 6),
              const ChipEstado.semantico(
                texto: 'Pendiente de sincronizar',
                significado: SignificadoChip.alerta,
                icono: Icons.sync_rounded,
              ),
            ],
          ],
        ),
        subtitle: Text(
          '${protegida ? 'Cliente protegido 🔒' : nombreClienteVentaServicio(v)}'
          '${esCasa ? ' · Casa' : ' · ${etiquetaMetodoServicio('${v['metodo'] ?? ''}')}'}'
          ' · ${v['registrado_por_nombre'] ?? ''}'
          '${insignia != null ? '\n$insignia' : ''}',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // X4-04: el importe protegido no se pinta.
            if (protegida)
              const Icon(Icons.lock_rounded,
                  size: 16, color: AppColores.naranja)
            else if (v['precio_unitario'] == null && !esCasa)
              // P-GES-52: fila incompleta (sin precio en la
              // fuente): se dice «Sin importe», no se inventa
              // un 0 CUP.
              const Text('Sin importe',
                  style: TextStyle(fontWeight: FontWeight.bold))
            else
              Text(
                  // P-GES-52: el reverso lleva su signo
                  // explícito (el monto ya nace negativo por
                  // la cantidad, pero la fila lo dice).
                  '${esReverso && monto > 0 ? '−' : ''}${fmtMonto(monto)} CUP',
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      // 1.36 H-B3 (136-724): lo revertido se
                      // marca SOLO en el importe (tachado), sin
                      // bajar la opacidad de toda la fila (el
                      // texto perdía contraste).
                      decoration: atenuada
                          ? TextDecoration.lineThrough
                          : null,
                      color: esReverso ? AppColores.error : null)),
            // 20×20 T2 · m070b-02: el IconButton
            // «Revertir» permanente de 48 dp sale de la
            // fila — revertir vive en el DETALLE de la
            // venta (al que la fila entera lleva), con su
            // flujo completo (motivo y polvo perdido); en
            // la fila era un botón de peligro siempre a un
            // toque junto al importe.
            // (Una venta en cola no tiene id de espejo: no
            // se puede revertir hasta que sincronice — su
            // salida es el Deshacer de los 15 s al vender;
            // esa regla vive en el detalle.)
          ],
        ),
      )));
    // 1.36 H-B3 (136-724): fuera el Opacity 0.55 global —
    // el estado revertido lo dicen el chip y el tachado del
    // importe, con el contraste del resto intacto.
    return tarjeta;
  }

  /// 10/25: la venta original de un reverso, por PK.
  /// 1.31 (Mejoras · Día): detalle único compartido con el
  /// Historial (servicios_detalle.dart): monto arriba, cliente
  /// protagonista y Revertir al pie.
  Future<void> _detalleVenta(Map<String, dynamic> v) async {
    // 1.50 A8b-17: el detalle lee espejos por dentro; un
    // fallo de BD se registra y se avisa.
    try {
      await _detalleVentaInterno(v);
    } catch (e) {
      AppLog.error('servicios', 'detalle_venta_fallo', d: '$e');
      _aviso('No se pudo abrir el detalle de la venta.', error: true);
    }
  }

  Future<void> _detalleVentaInterno(Map<String, dynamic> v) async {
    await mostrarDetalleVentaServicio(
      context,
      venta: v,
      pomos: _misPomos,
      protegida: !_esDueno &&
          _protegidosVentasIds
              .contains(parseIdClienteServicio(v['cliente_id'])),
      yaReversada: _reversadas.contains((v['id'] as num?)?.toInt()),
      onRevertir: (venta) => _revertir(venta),
    );
  }
}

/// 1.14 (D14): subtítulo del cliente en el selector de venta:
/// carnet + edad. Sin esto, dos hermanos con el mismo apellido
/// son indistinguibles y la venta cae en el equivocado (caso
/// 121/34 de 2026-10-26: la dosis se registró a Richard en vez
/// de a Cristian). La edad sale del carnet (6 primeros dígitos
/// = AAMMDD); con fecha imposible no se muestra edad, solo el
/// carnet. Se usa también en el cliente ya elegido, para
/// verificar ANTES de confirmar la venta.
String subtituloClienteVenta(Map<String, dynamic> c) {
  final carnet = '${c['carnet'] ?? ''}'.trim();
  if (carnet.isEmpty) return '';
  final edad = edadDeCarnet(carnet);
  return edad == null ? 'Carnet $carnet' : 'Carnet $carnet · $edad años';
}

/// 1.50 A8b-26: cuenta atrás VIVA de la ventana de Deshacer
/// en la hoja de cierre — se recompone cada segundo con la
/// misma función de negocio (la guarda de BD de 15 s no se
/// toca; esto solo hace veraz el texto).
class _TextoDeshacerVivo extends StatefulWidget {
  final DateTime cobradoEn;
  const _TextoDeshacerVivo({required this.cobradoEn});

  @override
  State<_TextoDeshacerVivo> createState() => _TextoDeshacerVivoState();
}

class _TextoDeshacerVivoState extends State<_TextoDeshacerVivo> {
  Timer? _reloj;

  @override
  void initState() {
    super.initState();
    _reloj = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _reloj?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final restantes =
        segundosRestantesDeshacer(widget.cobradoEn, ahoraHabana());
    return Text(
      restantes > 0
          ? 'Puedes deshacer en $restantes s'
          : 'La ventana para deshacer ya venció',
      style: AppTexto.secundario,
      textAlign: TextAlign.center,
    );
  }
}

/// Selector de cliente (lista completa del espejo + buscador).
class _DialogoCliente extends StatefulWidget {
  final List<Map<String, dynamic>> clientes;
  const _DialogoCliente({required this.clientes});

  @override
  State<_DialogoCliente> createState() => _DialogoClienteState();
}

class _DialogoClienteState extends State<_DialogoCliente> {
  final _ctrl = TextEditingController();
  // 1.49 (A8b-05): memoización del padrón ofrecible y del
  // filtrado por consulta — antes cada build (cada tecla)
  // reprocesaba el padrón entero y renormalizaba nombres.
  List<Map<String, dynamic>>? _ofrecidosCache;
  String? _qCache;
  List<Map<String, dynamic>>? _filtradosCache;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 1.36 H-B3 (136-726): búsqueda insensible a TILDES
    // («pena» encuentra «Peña»), no solo a mayúsculas.
    final q = textoBusquedaServicios(_ctrl.text.trim());
    // 1.14 (D14): buscar también por carnet (solo dígitos), para
    // distinguir homónimos por el documento y no solo por nombre.
    final qDigitos = q.replaceAll(_reNoDigitosServicios, '');
    // 1.39 (G-G-02): el padrón que el selector OFRECE pasa
    // el filtro del banco: con sesión de prueba solo se
    // puede vender una dosis a un cliente «Prueba Banco
    // …» (vender a uno real rebotaría en el servidor y
    // ensuciaría la corrida con una op rechazada).
    final ofrecidos = _ofrecidosCache ??= padronOfrecibleBanco(
        widget.clientes,
        sesionBanco: AuthService().esSesionBanco);
    if (_qCache != q || _filtradosCache == null) {
      _qCache = q;
      _filtradosCache = q.isEmpty
          ? ofrecidos
          : ofrecidos.where((c) {
              if (textoBusquedaServicios('${c['nombre'] ?? ''}')
                  .contains(q)) {
                return true;
              }
              // Cliente protegido (2026-10-26, Protegido 2 H4): al
              // protegido solo se llega por nombre, nunca por carnet.
              if (esVistaProtegida(c)) return false;
              if (qDigitos.isNotEmpty) {
                final carnet = '${c['carnet'] ?? ''}'
                    .replaceAll(_reNoDigitosServicios, '');
                if (carnet.contains(qDigitos)) return true;
              }
              return false;
            }).toList();
    }
    final filtrados = _filtradosCache!;
    return DialogoApp(
      titulo: 'Cliente del gym',
      iconoTitulo: Icons.person_search_rounded,
      // 1.36 H-B3 (136-724) ponía aquí un Padding propio
      // con los viewInsets; UI136-11 lo retira: DialogoApp
      // es un AlertDialog y la ruta del diálogo YA acolcha
      // sobre el teclado — la compensación propia la
      // duplicaba y encogía el área útil.
      contenido: SizedBox(
        width: double.maxFinite,
        // 1.50 A8b-27 (ADJ-150-11, acotada): la altura del
        // selector se acota a la ventana disponible — los
        // 380 fijos desbordaban en pantallas bajas/teclado.
        // El estado (consulta y filtrado) vive en el State:
        // se conserva durante la sesión del diálogo y no
        // entre ventas.
        height: 380.0 > MediaQuery.sizeOf(context).height * 0.62
            ? MediaQuery.sizeOf(context).height * 0.62
            : 380.0,
        child: Column(
          children: [
            TextField(
              controller: _ctrl,
              autofocus: true,
              decoration: const InputDecoration(
                // G06-9: el buscador también busca por carnet
                // (D14) — el hint dice su verdad.
                hintText: 'Buscar por nombre o carnet…',
                prefixIcon: Icon(Icons.search_rounded),
                border: OutlineInputBorder(),
                contentPadding:
                    EdgeInsets.symmetric(horizontal: AppEspacio.md, vertical: AppEspacio.sm),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: filtrados.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(AppEspacio.lg),
                        child: Text(
                          // v1.8.1: distinguir «el teléfono aún no
                          // tiene clientes» de «la búsqueda no dio
                          // resultados» (confusión de campo 2026-10-23).
                          ofrecidos.isEmpty
                              ? (widget.clientes.isEmpty
                                  ? 'No hay clientes cargados en este teléfono.\n'
                                      'Sincroniza la app y vuelve a intentarlo.'
                                  // 1.39 (G-G-02): hay padrón,
                                  // pero ninguno ofrecible a
                                  // esta sesión de prueba.
                                  : 'Sin clientes de prueba en este '
                                      'teléfono: esta cuenta solo '
                                      'vende a clientes '
                                      '«Prueba Banco …».')
                              : 'Sin resultados para «$q»',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: filtrados.length,
                      itemBuilder: (_, i) {
                        final c = filtrados[i];
                        // 1.39 (Argón M3A-06): tolerante
                        // vía LocalDb.cuentaCasaDe.
                        final casa = LocalDb.cuentaCasaDe(c);
                        final sub = subtituloClienteVenta(c);
                        // Cliente protegido (2026-10-26, A3):
                        // solo nombre y candado (sin subtítulo con
                        // carnet/edad) y la selección se intercepta
                        // en el acto; el diálogo queda abierto.
                        return ListTile(
                          title: Text('${c['nombre'] ?? ''}'),
                          subtitle: esVistaProtegida(c)
                              ? null
                              : (sub.isEmpty ? null : Text(sub)),
                          trailing: esVistaProtegida(c)
                              ? const Icon(Icons.lock_rounded,
                                  color: AppColores.naranja)
                              : casa
                                  ? const ChipEstado.semantico(
                                      texto: 'Casa',
                                      significado:
                                          SignificadoChip.alerta,
                                      icono: Icons.star_rounded,
                                    )
                                  : null,
                          onTap: () {
                            if (esVistaProtegida(c)) {
                              mostrarSnack(context, mensajeClienteProtegido, significado: SignificadoChip.alerta);
                              return;
                            }
                            Navigator.pop(context, c);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
      ],
    );
  }
}


/// 1.25 T95: foto del producto en la tarjeta del pomo
/// de Servicios (mismo resolver que el catálogo; el
/// futuro vive en el State, nunca en el build).
// 1.49 (A8b-08): la resolución vive en FotoResueltaSuplemento
// (compartida con Admin y el catálogo); aquí queda solo la
// presentación de esta pantalla.
class _FotoPomoServicios extends StatelessWidget {
  final Map<String, dynamic> sup;
  const _FotoPomoServicios({required this.sup});

  @override
  Widget build(BuildContext context) {
    return FotoResueltaSuplemento(
      sup: sup,
      builder: (ctx, f, estado, error) {
        if (f == null) {
          return IconoModuloBadge.naranja(
              Icons.local_drink_rounded);
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(AppRadio.md),
          child: Image(
            image: providerFotoAcotada(FileImage(f), ancho: 200),
            width: 44,
            height: 44,
            fit: BoxFit.cover,
            // 1.36 H-B3 (136-725): la foto del pomo entra con
            // fundido (antes sustituía al badge en seco) y un
            // error conserva el badge del mismo tamaño.
            errorBuilder: (_, __, ___) =>
                IconoModuloBadge.naranja(Icons.local_drink_rounded),
            frameBuilder: (ctx, child, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded) return child;
              return AnimatedOpacity(
                opacity: frame == null ? 0 : 1,
                // UI136-07: por la guarda de «Reducir
                // movimiento» (el ctx del frameBuilder).
                duration:
                    AppMovimiento.resuelta(ctx, AppMovimiento.corta),
                child: child,
              );
            },
          ),
        );
      },
    );
  }
}

/// Resultado del diálogo principal de venta de servicios:
/// las elecciones del formulario al Cobrar/Registrar.
typedef _ResultadoVentaServicio = ({
  Map<String, dynamic>? cliente,
  bool paraDuenoCasa,
  String metodo,
  int cantidad,
  int? vendedorSel,
  int? responsableSel,
  String comisionTexto,
});

/// 1.30 (Oleada 7, clase B): el diálogo principal de venta
/// de servicios como StatefulWidget propio: posee y dispone
/// comisionCtrl en su `dispose` y guarda el estado del
/// formulario (cliente, método, cantidad, roles) — antes el
/// controlador se creaba en _venderInterno y nunca se
/// liberaba. Recibe el contexto ya calculado por la pantalla
/// (tope silencioso, titular del pomo, ajustes, personas) y
/// devuelve las elecciones al cobrar; cancelar devuelve
/// null. EXCLUIDOS de esta oleada (MEDIA-03): «Salida sin
/// venta» y «Revertir venta» — serán HojaAccion en D3.
/// F3B-10 (1.48), PURO: las partes del conteo del cuadre
/// que se pintan — Servicios (dosis), Agua y Casa SOLO si
/// son > 0 (la regla de ceros de la casa llevada a las
/// columnas del cuadre; sin ampliar visibilidad por rol:
/// el cuadre que se reparte es el de la vista visible).
({bool servicios, bool agua, bool casa}) partesVisiblesCuadre({
  required int dosis,
  required int agua,
  required int casa,
}) =>
    (servicios: dosis > 0, agua: agua > 0, casa: casa > 0);

/// F3B-10 (1.48), PURO: el total héroe del cuadre de la
/// vista visible — efectivo + transferencia de ESA vista
/// (la personal o la del gym, nunca mezcladas). Es la
/// suma de las dos cifras que la propia tarjeta desglosa:
/// ninguna fórmula de dinero nueva.
double totalHeroeCuadre(Map<String, dynamic> c) =>
    ((c['efectivo'] as num?)?.toDouble() ?? 0) +
    ((c['transferencia'] as num?)?.toDouble() ?? 0);

/// F3B-09 (1.48): UNA fila de la anatomía de recibo de la
/// venta rápida — la comparten la revisión del diálogo y
/// la hoja de cierre, para que la venta se lea igual antes
/// y después de confirmar (cifras tabulares, como manda la
/// casa para el dinero).
Widget filaReciboVenta(String concepto, String valor,
    {bool heroe = false}) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(
          child: Text(concepto,
              style:
                  heroe ? AppTexto.subtitulo : AppTexto.secundario),
        ),
        Text(
          valor,
          style: (heroe ? AppTexto.titulo : AppTexto.cuerpo)
              .copyWith(fontFeatures: const [
            FontFeature.tabularFigures(),
          ]),
        ),
      ],
    ),
  );
}

class _DialogoVentaServicio extends StatefulWidget {
  final String tipo;
  final int topeCantidad;
  final int? pomoTitularTid;
  final String metodoInicial;
  final Map<String, dynamic> ajustes;
  final int aguaSaldo;
  final Map<int, String> personas;
  final int? miTid;
  final bool esDueno;
  final String comisionInicial;
  final Future<Map<String, dynamic>?> Function() alElegirCliente;
  // 1.30 (Oleada 10, FICHA-01): cliente con el que el
  // diálogo NACE elegido (desde la ficha); null = se
  // elige dentro, como siempre.
  final Map<String, dynamic>? clienteInicial;
  // 20×20 T3 · m058-01: el dueño vende parado en el pomo
  // de un entrenador y NO tiene pomo propio del mismo
  // suplemento — vender «a nombre de: Yo» es imposible
  // (S-1) y el diálogo lo dice dentro, no tras cerrar.
  final bool duenoSinPomoPropio;
  // 20×20 T3 · m058-01: saldo del pomo propio del dueño
  // (cuando vender «a nombre de: Yo» sí es posible): la
  // cantidad topa contra ESE saldo dentro del diálogo.
  final int? saldoPomoPropio;
  const _DialogoVentaServicio({
    required this.tipo,
    required this.topeCantidad,
    required this.pomoTitularTid,
    required this.metodoInicial,
    required this.ajustes,
    required this.aguaSaldo,
    required this.personas,
    required this.miTid,
    required this.esDueno,
    required this.comisionInicial,
    required this.alElegirCliente,
    this.clienteInicial,
    this.duenoSinPomoPropio = false,
    this.saldoPomoPropio,
  });

  @override
  State<_DialogoVentaServicio> createState() =>
      _DialogoVentaServicioState();
}

class _DialogoVentaServicioState extends State<_DialogoVentaServicio> {
  late Map<String, dynamic> _ajustes;
  late Map<int, String> _personas;
  late int? _miTid;
  late bool _esDueno;
  late int _aguaSaldo;
  late String tipo;
  late int topeCantidad;
  late int? pomoTitularTid;
  Map<String, dynamic>? cliente;
  var paraDuenoCasa = false;
  late String metodo;
  var cantidad = 1;
  late int? vendedorSel;
  late int? responsableSel;
  late final TextEditingController comisionCtrl;
  // 1.23 S-3: error de validación de la comisión, visible
  // DENTRO del diálogo (antes un valor vacío caía en silencio
  // al default y uno inválido contaminaba el payload).
  var errorComision = '';

  /// F3B-09 (1.48): fase del diálogo — false = formulario
  /// en el orden de decisión (producto → cliente →
  /// cantidad con su total); true = revisión-recibo única
  /// en la misma hoja, antes de confirmar.
  var _enRevision = false;

  @override
  void initState() {
    super.initState();
    _ajustes = widget.ajustes;
    _personas = widget.personas;
    _miTid = widget.miTid;
    _esDueno = widget.esDueno;
    _aguaSaldo = widget.aguaSaldo;
    tipo = widget.tipo;
    topeCantidad = widget.topeCantidad;
    pomoTitularTid = widget.pomoTitularTid;
    metodo = widget.metodoInicial;
    vendedorSel = pomoTitularTid;
    responsableSel = pomoTitularTid;
    comisionCtrl =
        TextEditingController(text: widget.comisionInicial);
    // FICHA-01: desde la ficha, el cliente ya viene.
    cliente = widget.clienteInicial;
  }

  @override
  void dispose() {
    comisionCtrl.dispose();
    super.dispose();
  }

  /// F3B-09: una fila de la anatomía de recibo compartida
  /// por la revisión del diálogo y la hoja de cierre.
  Widget _filaRecibo(String concepto, String valor,
          {bool heroe = false}) =>
      filaReciboVenta(concepto, valor, heroe: heroe);

  /// 20×20 T3 · m058-01: vender «a nombre de: Yo» sin
  /// pomo propio del suplemento es imposible (S-1) — el
  /// diálogo lo juzga aquí dentro, con el aviso junto al
  /// selector, en vez de tras cerrar perdiendo el
  /// formulario.
  bool get _vendeYoSinPomo =>
      widget.duenoSinPomoPropio && vendedorSel == _miTid;

  /// 20×20 T3 · m058-01: tope de cantidad EFECTIVO —
  /// vendiendo «a nombre de: Yo», la venta sale del pomo
  /// propio: su saldo topa dentro del diálogo (136-720 ya
  /// no se descubre tras cerrar).
  int get _topeDosisEfectivo {
    var t = topeCantidad;
    final s = widget.saldoPomoPropio;
    if (vendedorSel == _miTid && s != null && s < t) t = s;
    return t;
  }

  /// 20×20 T5 · m074bb-03: tope del stepper de cantidad
  /// de la venta simple (ver su uso en el build).
  int get _topeStepperCantidad => tipo == 'agua_suelta'
      ? _aguaSaldo
      : tipo == 'dosis_con_agua' && _aguaSaldo < _topeDosisEfectivo
          ? _aguaSaldo
          : _topeDosisEfectivo;

  /// 20×20 T3 · m058-01: vender «a nombre de: Yo» con el
  /// pomo propio vacío también es imposible, y se dice
  /// dentro igual que el caso sin pomo.
  bool get _vendeYoSinSaldo =>
      vendedorSel == _miTid &&
      widget.saldoPomoPropio != null &&
      widget.saldoPomoPropio! < 1;

  /// F3B-09: validación de la comisión tecleada (la misma
  /// de siempre, 1.23 S-3): true si el formulario puede
  /// pasar a revisión / confirmarse.
  bool _comisionValida(double precioUnit, bool esCasa) {
    if (_esDueno &&
        tipo != 'agua_suelta' &&
        vendedorSel != _miTid &&
        !esCasa) {
      // 20×20 T5 · m088-02 (familia): parser único
      // también al validar la comisión del formulario.
      final c = parsearMontoTeclado(comisionCtrl.text);
      if (c == null || !c.isFinite || c < 0 || c > precioUnit) {
        setState(() => errorComision =
            'Comisión inválida: escribe un monto '
            'entre 0 y ${fmtMonto(precioUnit)} CUP');
        return false;
      }
    }
    if (errorComision.isNotEmpty) {
      setState(() => errorComision = '');
    }
    return true;
  }

  void _confirmarVenta() {
    Navigator.pop(context, (
      cliente: cliente,
      paraDuenoCasa: paraDuenoCasa,
      metodo: metodo,
      cantidad: cantidad,
      vendedorSel: vendedorSel,
      responsableSel: responsableSel,
      comisionTexto: comisionCtrl.text,
    ));
  }

  /// F3B-09: la revisión-recibo ÚNICA antes de confirmar:
  /// la misma anatomía que la hoja de cierre (producto,
  /// cliente, cantidad, precio, método, roles y total
  /// héroe), sin un segundo formato de confirmación.
  Widget _contenidoRevision(bool esCasa, double precioUnit) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _filaRecibo('Producto', etiquetaTipoServicio(tipo)),
        _filaRecibo(
          'Cliente',
          esCasa
              ? 'Consumo del dueño (Casa)'
              : '${(cliente?['nombre'] as String?) ?? 'Sin identificar'}'
                  // 20×20 T5 · m073-02: el subtítulo del
                  // cliente (carnet/edad) también va en la
                  // revisión — se calculaba en el build y
                  // no llegaba aquí.
                  '${cliente == null || subtituloClienteVenta(cliente!).isEmpty ? '' : ' · ${subtituloClienteVenta(cliente!)}'}',
        ),
        _filaRecibo(
          tipo == 'agua_suelta' ? 'Pomos' : 'Dosis',
          '× $cantidad',
        ),
        if (!esCasa) ...[
          _filaRecibo(
            tipo == 'agua_suelta' ? 'Precio por pomo' : 'Precio por dosis',
            '${fmtMonto(precioUnit)} CUP',
          ),
          _filaRecibo(
            'Método',
            metodo == 'efectivo' ? 'Efectivo' : 'Transferencia',
          ),
          if (_esDueno && vendedorSel != null)
            _filaRecibo(
              'A nombre de',
              vendedorSel == _miTid
                  ? 'Yo (dueño)'
                  : (_personas[vendedorSel] ?? 'Entrenador'),
            ),
          // 20×20 T5 · m073-01: el responsable de la
          // entrega del efectivo también se confirma en
          // la revisión (va en el payload y no se veía).
          if (_esDueno &&
              metodo == 'efectivo' &&
              vendedorSel != _miTid &&
              responsableSel != null)
            _filaRecibo(
              'Efectivo lo entrega',
              responsableSel == _miTid
                  ? 'Yo (dueño)'
                  : (_personas[responsableSel] ?? 'El vendedor'),
            ),
          if (_esDueno &&
              tipo != 'agua_suelta' &&
              vendedorSel != _miTid)
            _filaRecibo(
              'Comisión',
              // 20×20 T5 · m073-03: la cifra parseada y
              // formateada, no el texto crudo («1.500»
              // salía tal cual y el vacío disfrazado
              // de «0 CUP» sin parsear).
              comisionCtrl.text.trim().isEmpty
                  ? '0 CUP'
                  : (parsearMontoTeclado(comisionCtrl.text) == null
                      ? 'sin definir — revísala'
                      : '${fmtMonto(parsearMontoTeclado(comisionCtrl.text))} CUP'),
            ),
        ],
        const Divider(height: 20),
        _filaRecibo(
          'Total',
          esCasa
              ? 'Sin cobro'
              : '${fmtMonto(precioUnit * cantidad)} CUP',
          heroe: true,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // 1.39 (Argón M3A-06): tolerante vía LocalDb.cuentaCasaDe.
    final esCasaCliente =
        cliente != null && LocalDb.cuentaCasaDe(cliente!);
    // 1.14 (D14): carnet + edad del elegido, para verificar
    // antes de confirmar la venta.
    final subCliente =
        cliente == null ? '' : subtituloClienteVenta(cliente!);
    // Rectificación de Jc (2026-11-23): a un cliente con
    // Cuenta a la Casa se le COBRA la venta como a cualquiera
    // (la Casa exime la mensualidad y da la app completa, no
    // las ventas). El modo sin cobro queda solo para el
    // consumo propio del dueño (sin cliente); esCasaCliente
    // sigue vivo solo como distintivo informativo.
    final esCasa = paraDuenoCasa;
    // Ítem 7: el precio depende del método elegido y se
    // recalcula en vivo al alternar Efectivo/Transferencia.
    // 1.50 A8b-22: como en la venta múltiple, un método solo
    // se ofrece si está activo Y su precio es > 0 — antes la
    // venta simple dejaba elegir un método a precio 0 y el
    // rechazo llegaba tarde, en el payload. El Consumo Casa
    // no depende de esta lista (conserva su vía).
    final metodosActivos = <String>[
      for (final m in const ['efectivo', 'transferencia'])
        if (metodoServicioActivo(_ajustes, tipo, m) &&
            precioServicioMetodo(_ajustes, tipo, m) > 0)
          m,
    ];
    // 20×20 T5 · m073-06/m075a-01: el método se recorta
    // contra los activos antes de calcular el precio y
    // de pintar el SegmentedButton — un metodoInicial ya
    // inactivo no llega ni a la revisión ni al payload.
    if (!esCasa &&
        metodosActivos.isNotEmpty &&
        !metodosActivos.contains(metodo)) {
      metodo = metodosActivos.first;
    }
    final precioUnit =
        precioServicioMetodo(_ajustes, tipo, metodo);
    // F3B-09: fase de revisión — la misma hoja, con la
    // anatomía de recibo; «Cobrar» confirma desde aquí.
    if (_enRevision) {
      return DialogoApp(
        titulo: 'Revisar la venta',
        iconoTitulo: Icons.receipt_long_rounded,
        contenido: _contenidoRevision(esCasa, precioUnit),
        acciones: [
          TextButton(
            onPressed: () => setState(() => _enRevision = false),
            child: const Text('Volver'),
          ),
          FilledButton(
            onPressed: (esCasa || metodosActivos.isNotEmpty)
                ? () {
                    if (!_comisionValida(precioUnit, esCasa)) {
                      setState(() => _enRevision = false);
                      return;
                    }
                    _confirmarVenta();
                  }
                : null,
            child: Text(esCasa ? 'Registrar' : 'Cobrar'),
          ),
        ],
      );
    }
    return DialogoApp(
      // 1.31 (Mejoras · nombres únicos): el título del
      // diálogo es el nombre único del producto.
      titulo: etiquetaTipoServicio(tipo),
      iconoTitulo: Icons.bolt_rounded,
      // UI136-11: el contenido rueda — en pantallas bajas
      // o con la escala de letra grande, la Column sin
      // scroll desbordaba el diálogo.
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // F3B-09: el precio POR UNIDAD se lee antes de
          // decidir; el total vive junto al stepper de
          // cantidad (abajo), no en una cabecera separada.
          Text(
            esCasa
                ? 'Consumo del dueño · sin cobro'
                : '${fmtMonto(precioUnit)} CUP'
                    '${tipo == 'agua_suelta' ? ' por pomo' : ' por dosis'}',
            style: AppTexto.titulo,
          ),
          // v1.8.1 (pedido de Jc 2026-10-23): el diálogo de agua
          // muestra cuántos pomos quedan (el tope ya existía en
          // el selector de cantidad, pero el número no se veía).
          if (tipo == 'agua_suelta') ...[
            const SizedBox(height: 4),
            Text(
              _aguaSaldo > 0
                  ? 'En inventario: $_aguaSaldo pomos'
                  : '⚠️ Sin pomos en inventario',
              style: AppTexto.secundario,
            ),
          ],
          const SizedBox(height: 12),
          // F3B-09: orden de decisión — primero el CLIENTE…
          // v1.8.1 (pedido de Jc 2026-10-23): el cliente se elige
          // en un campo completo y evidente, como en la venta de
          // suplementos — el botón «Elegir» pequeño no se
          // percibía como buscador de clientes del gym.
          InkWell(
            borderRadius: BorderRadius.circular(AppRadio.md),
            onTap: () async {
              final sel = await widget.alElegirCliente();
              if (sel != null) {
                setState(() {
                  cliente = sel;
                  paraDuenoCasa = false;
                });
              }
            },
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                  horizontal: AppEspacio.md, vertical: 6),
              decoration: BoxDecoration(
                border: Border.all(color: AppColores.borde(context)),
                borderRadius: BorderRadius.circular(AppRadio.md),
              ),
              child: Row(
                children: [
                  const Icon(Icons.person_search_rounded, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      cliente == null
                          ? 'Cliente: sin identificar — toca para elegir del gym'
                          : 'Cliente: ${cliente!['nombre']}'
                              '${subCliente.isEmpty ? '' : ' · $subCliente'}',
                      style: AppTexto.cuerpo,
                    ),
                  ),
                  if (cliente != null)
                    // 1.40 (ADJ-SISG-05): fuera la densidad
                    // compacta — el botón de quitar cliente
                    // vuelve al suelo táctil de 48 dp.
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () =>
                          setState(() => cliente = null),
                    )
                  else
                    const Icon(Icons.chevron_right_rounded, size: 20),
                ],
              ),
            ),
          ),
          if (esCasaCliente)
            // P-GES-52: «Cuenta Casa · se cobra igual» — la
            // Casa del cliente no exime la venta.
            const ChipEstado.semantico(
              texto: 'Cuenta Casa · se cobra igual',
              significado: SignificadoChip.alerta,
              icono: Icons.star_rounded,
            ),
          if (_esDueno && cliente == null)
            // 20×20 T5 · m074ba-03: la Casa va PLEGADA
            // (como en la múltiple, m062aa-02), no un
            // CheckboxListTile completo en cada venta.
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(
                  paraDuenoCasa
                      ? 'Consumo Casa (para el dueño) · marcado'
                      : 'Consumo Casa (para el dueño)',
                  style: AppTexto.cuerpo),
              children: [
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                      'Es consumo del dueño: sin cobro'),
                  value: paraDuenoCasa,
                  onChanged: (v) => setState(
                      () => paraDuenoCasa = v ?? false),
                ),
              ],
            ),
          // F3B-09: …después la CANTIDAD, con el TOTAL pegado
          // al stepper (antes el stepper cerraba el diálogo
          // y el total vivía en la cabecera).
          // 1.25 T34: el selector de cantidad ya no es
          // solo del agua: vender 3 dosis al mismo
          // cliente dejaba de exigir 3 diálogos. El
          // tope del agua es su inventario (visible);
          // el de la dosis, el saldo del pomo SIN
          // enseñarlo (topeCantidad).
          const SizedBox(height: 12),
          // 20×20 T5 · m074bb-03: el tope del stepper con
          // NOMBRE (antes un doble ternario dentro del
          // onPressed, ilegible y fácil de romper al
          // tocarlo): agua suelta → su inventario; dosis
          // con agua → el menor entre el agua disponible
          // y el saldo del pomo; dosis sin agua → el
          // saldo del pomo.
          Row(
            children: [
              Text(tipo == 'agua_suelta' ? 'Pomos:' : 'Dosis:'),
              IconButton(
                onPressed: cantidad > 1
                    ? () => setState(() => cantidad--)
                    : null,
                icon: const Icon(Icons.remove_circle_outline_rounded),
              ),
              Text('$cantidad',
                  style: AppTexto.titulo),
              IconButton(
                // 1.49 DIN2-4-04 (c): la dosis CON agua consume
                // un pomo de agua por dosis — su stepper topa
                // también por el agua común disponible, no solo
                // por dosis (antes se elegía de más y el registro
                // lanzaba «Sin pomos de agua» al confirmar).
                onPressed: cantidad < _topeStepperCantidad
                    ? () => setState(() => cantidad++)
                    : null,
                icon: const Icon(Icons.add_circle_outline_rounded),
              ),
              // FIX-SUITE 1.48 (b): el total va en Expanded,
              // no tras un Spacer — F3B-09 lo pegó al stepper
              // y a 360 dp con la fuente ×1.3 la fila pedía
              // 162 px más de los que el diálogo tiene: el
              // total cede y se parte en dos líneas pegado a
              // la derecha antes que desbordar la fila.
              Expanded(
                child: Text(
                  esCasa
                      ? 'Sin cobro'
                      : '= ${fmtMonto(precioUnit * cantidad)} CUP',
                  textAlign: TextAlign.right,
                  style: AppTexto.subtitulo.copyWith(
                      fontWeight: FontWeight.bold,
                      fontFeatures: const [
                        FontFeature.tabularFigures()
                      ]),
                ),
              ),
            ],
          ),
          if (!esCasa) ...[
            const SizedBox(height: 8),
            // Ítem 7: solo se ofrecen los métodos HABILITADOS
            // del producto; sin ninguno, aviso claro y el
            // botón Cobrar queda deshabilitado (la Casa no
            // cobra y no se ve afectada).
            if (metodosActivos.isEmpty)
              Text(
                // F2B-04: la causa junto a la acción, sin remitir
                // al entrenador a una pantalla que no puede ver.
                _esDueno
                    ? 'Este producto no tiene métodos de cobro '
                        'habilitados: actívalos en Servicios → '
                        'Precios y comisión.'
                    : 'Este producto no tiene métodos de cobro '
                        'habilitados: avisa al dueño para venderlo.',
                style: AppTexto.secundario.copyWith(
                    color: AppColores.errorTexto(context),
                    fontWeight: FontWeight.bold),
              )
            else
              // v1.8.1: sin iconos — con icono, «Transferencia»
              // se partía en dos líneas en el diálogo (visto por
              // Jc en campo el 2026-10-23).
              SegmentedButton<String>(
                segments: [
                  for (final m in metodosActivos)
                    ButtonSegment(
                        value: m,
                        label: Text(m == 'efectivo'
                            ? 'Efectivo'
                            : 'Transferencia')),
                ],
                selected: {metodo},
                onSelectionChanged: (s) =>
                    setState(() => metodo = s.first),
              ),
            // Ítem 8: el dueño vende «a nombre de» otro y
            // decide quién gana la comisión y quién entrega
            // el efectivo de ESTA venta.
            if (_esDueno) ...[
              const SizedBox(height: 8),
              // Ronda 3: fila rótulo+selector de la casa
              // (_FilaRotuloSelector), fuera el 50/50.
              _FilaRotuloSelector(
                rotulo: 'A nombre de:',
                selector: SelectorIron<int?>(
                  valor: vendedorSel,
                  tituloPanel: 'A nombre de',
                  opciones: [
                    if (pomoTitularTid != null &&
                        pomoTitularTid != _miTid)
                      OpcionSelector<int?>(
                          pomoTitularTid,
                          _personas[pomoTitularTid] ??
                              'Entrenador'),
                    if (_miTid != null)
                      OpcionSelector<int?>(_miTid, 'Yo (dueño)'),
                    if (tipo == 'agua_suelta')
                      for (final e in _personas.entries)
                        if (e.key != _miTid &&
                            e.key != pomoTitularTid)
                          OpcionSelector<int?>(e.key, e.value),
                  ],
                  alCambiar: (v) => setState(() {
                    // 20×20 T5 · m075a-07: como en la
                    // múltiple (m062b-02): el responsable
                    // solo sigue al vendedor si venía
                    // siguiéndolo; una entrega asignada
                    // a mano se conserva y un retorno
                    // null no fuerza nada.
                    if (v != null && v != vendedorSel) {
                      final seguiaAlVendedor =
                          responsableSel == vendedorSel;
                      vendedorSel = v;
                      if (seguiaAlVendedor) {
                        responsableSel = vendedorSel;
                      }
                    }
                    // 20×20 T3 · m058-01: al pasar a «Yo»,
                    // la cantidad se recorta al saldo del
                    // pomo propio si lo excedía.
                    if (_topeDosisEfectivo >= 1 &&
                        cantidad > _topeDosisEfectivo) {
                      cantidad = _topeDosisEfectivo;
                    }
                  }),
                ),
              ),
              // 20×20 T3 · m058-01: el bloqueo de vender
              // «a nombre de: Yo» sin pomo propio (o con el
              // pomo propio vacío) se dice AQUÍ, junto al
              // selector — no tras cerrar el diálogo.
              if (_vendeYoSinPomo)
                Padding(
                  padding: const EdgeInsets.only(top: AppEspacio.xs),
                  child: Text(
                    'Vendes a tu nombre pero no tienes un '
                    'pomo propio de este suplemento: abre '
                    'uno en Administración o vende a nombre '
                    'del titular del pomo.',
                    style: AppTexto.secundario
                        .copyWith(color: AppColores.error),
                  ),
                ),
              if (_vendeYoSinSaldo)
                Padding(
                  padding: const EdgeInsets.only(top: AppEspacio.xs),
                  child: Text(
                    'Tu pomo principal de este suplemento '
                    'no tiene dosis: vende a nombre del '
                    'titular del pomo o rellena el tuyo.',
                    style: AppTexto.secundario
                        .copyWith(color: AppColores.error),
                  ),
                ),
              // 1.39 (Argón M3A-01): para el agua suelta el
              // campo de comisión ni se ofrece — su comisión
              // es 0 por regla (A5), no un dato editable.
              if (vendedorSel != _miTid) ...[
                if (tipo != 'agua_suelta') ...[
                  TextField(
                    controller: comisionCtrl,
                    keyboardType: const TextInputType
                        .numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                        labelText: 'Comisión para '
                            '${_personas[vendedorSel] ?? 'el entrenador'} (CUP)'),
                  ),
                  if (errorComision.isNotEmpty)
                    Padding(
                      padding:
                          const EdgeInsets.only(top: AppEspacio.xs),
                      child: Text(errorComision,
                          style: AppTexto.secundario.copyWith(
                              color: AppColores.error)),
                    ),
                ],
              ],
              if (metodo == 'efectivo' &&
                  vendedorSel != _miTid)
                _FilaRotuloSelector(
                  rotulo: 'Efectivo lo entrega:',
                  selector: SelectorIron<int?>(
                    valor: responsableSel,
                    tituloPanel: 'Efectivo lo entrega',
                    opciones: [
                      OpcionSelector<int?>(
                          vendedorSel,
                          _personas[vendedorSel] ??
                              'El vendedor'),
                      if (_miTid != null)
                        OpcionSelector<int?>(
                            _miTid, 'Yo (dueño)'),
                    ],
                    alCambiar: (v) => setState(
                        () => responsableSel = v ?? responsableSel),
                  ),
                ),
            ],
          ],
          // F3B-09: notas y motivo de precio distinto no
          // existen en este formulario — no aplican y no
          // se pintan (la revisión los sumaría aquí si
          // nacieran, nunca como campos vacíos fijos).
          ],
        ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          // 20×20 T3 · m058-01: sin pomo propio (o vacío)
          // no se pasa a revisión vendiendo «a nombre de:
          // Yo» — el motivo está escrito junto al selector.
          onPressed: (esCasa || metodosActivos.isNotEmpty) &&
                  !_vendeYoSinPomo &&
                  !_vendeYoSinSaldo
              ? () {
                  // 1.23 S-3: la comisión tecleada se
                  // valida ANTES de pasar a la revisión:
                  // vacía, no numérica, negativa o mayor
                  // que el precio → error visible aquí,
                  // sin encolar nada.
                  if (!_comisionValida(precioUnit, esCasa)) return;
                  setState(() => _enRevision = true);
                }
              : null,
          child: const Text('Revisar'),
        ),
      ],
    );
  }
}
