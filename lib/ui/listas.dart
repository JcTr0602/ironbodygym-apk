/// Listas: vencen hoy, atrasados, por vencer. Con mini foto y pago rápido.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_log.dart';
import '../auth.dart';
import '../congelaciones_gestion.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../permisos_entrenador.dart';
import '../tiempo.dart';
import '../sync.dart';
import '../cliente_protegido.dart';
import '../precio_cobro.dart';
import '../tarifa_especial.dart';
import 'acciones_acceso.dart';
import 'actividad.dart';
import 'app_bar.dart';
import 'buscar.dart';
import 'skeleton.dart';
import 'aviso_persistente.dart';
import 'componentes.dart';
import 'permisos_ui.dart';
import 'dialogo_pago.dart';
import 'hoja_accion.dart';
import 'preview_cobro.dart';
import 'primitivas.dart';
import 'diseno.dart';
import 'ficha.dart';
import 'widgets.dart';

/// 1.23 (Delta Argón 4ª#6): un solo RegExp reutilizado — antes
/// se construía uno nuevo por cliente en cada búsqueda.
final _reNoDigitosListas = RegExp(r'[^0-9]');
final _reEspaciosListas = RegExp(r'\s+');

/// 1.39 (G-B-08, corrección de 136-236): método del estimado
/// de Listas derivado de la tarifa especial. La fila de
/// `tarifa_especial` NO tiene clave `metodo` (su esquema solo
/// trae `monto_efectivo`/`monto_transferencia`): la versión
/// original de 136-236 leía `especial['metodo']`, siempre
/// vacío, y el estimado caía siempre a efectivo — una
/// especial SOLO-transferencia se estimaba al estándar en
/// efectivo. PURO: transferencia solo si la fila trae monto
/// de transferencia y NO trae monto en efectivo; en cualquier
/// otro caso rige la convención de la cabecera (efectivo),
/// y `precioCobroConEspecial` resuelve el monto de ese
/// método (o cae al siguiente escalón si es null).
String metodoEstimadoDeEspecial(Map<String, dynamic>? especial) {
  if (especial != null &&
      especial['monto_efectivo'] == null &&
      especial['monto_transferencia'] != null) {
    return 'transferencia';
  }
  return 'efectivo';
}

/// Buscador de Listas (16/25, PURO): coincide por nombre o
/// por dígitos del teléfono.
/// 1.29 (Oleada 3, FB-01 · D-B1-02): los dígitos se contrastan
/// con el teléfono EFECTIVO (movil primero; ver
/// telefonoEfectivoLocal en negocio.dart): antes solo se miraba
/// `telefono`, así que un migrado — cuyo número real vive en
/// `movil` y cuyo `telefono` puede traer el carnet — no se
/// encontraba buscando su número, y buscar los dígitos de su
/// carnet lo «encontraba» como si fueran su teléfono.
/// 1.37 (137-24): el nombre casa como el de Buscar — sin
/// tildes y por tokens en cualquier orden: «jose» encuentra
/// a «José» y «perez juan» a «Juan Pérez». Antes era una
/// subcadena literal y ambas búsquedas salían vacías.
/// La consulta de Listas preparada UNA vez (A10-01·f):
/// antes cada cliente por tecla repetía sinTildes(q), el
/// split por espacios y el cálculo de dígitos.
class ConsultaBusquedaListas {
  final String q;
  final List<String> tokens;
  final String digQ;
  const ConsultaBusquedaListas(this.q, this.tokens, this.digQ);
}

ConsultaBusquedaListas prepararConsultaListas(String texto) {
  final q = texto.trim().toLowerCase();
  final tokens = sinTildes(q)
      .split(_reEspaciosListas)
      .where((t) => t.isNotEmpty)
      .toList();
  var digQ = q.replaceAll(_reNoDigitosListas, '');
  // Pegado con prefijo país: se contrasta por los 8 dígitos.
  if (digQ.length == 10 && digQ.startsWith('53')) {
    digQ = digQ.substring(2);
  }
  return ConsultaBusquedaListas(q, tokens, digQ);
}

bool coincideBusquedaListas(Map<String, dynamic> c, String texto) =>
    coincideConConsultaListas(c, prepararConsultaListas(texto));

bool coincideConConsultaListas(
    Map<String, dynamic> c, ConsultaBusquedaListas consulta) {
  final q = consulta.q;
  if (q.isEmpty) return true;
  final nombreN = sinTildes('${c['nombre'] ?? ''}').toLowerCase();
  final tokens = consulta.tokens;
  if (tokens.isNotEmpty && tokens.every(nombreN.contains)) {
    return true;
  }
  final digQ = consulta.digQ;
  if (digQ.isNotEmpty) {
    final tel = telefonoEfectivoLocal(c);
    // A10-22·f: el teléfono efectivo también va a dígitos:
    // guardado con espacios, guiones o prefijo, en crudo no
    // contenía la consulta ya normalizada y no se encontraba.
    final telDig = tel.replaceAll(_reNoDigitosListas, '');
    if (telDig.isNotEmpty && telDig.contains(digQ)) return true;
    // F2G-14 (122-08): la fila ENSEÑA el carnet como
    // desambiguador — teclearlo tiene que encontrar al cliente.
    final carnet = '${c['carnet'] ?? ''}'.replaceAll(_reNoDigitosListas, '');
    if (carnet.isNotEmpty && carnet.contains(digQ)) return true;
  }
  return false;
}

/// 1.25 Panel 12: una vista guardada de Listas = pestaña +
/// orden + búsqueda, con nombre propio. El chip enseña su
/// ALCANCE («Atrasados -30d · Días restantes») para saber
/// qué cubre sin abrirla.
/// 1.39 (G1-03, nº72 del consolidado): banda de Listas a la
/// que va un cliente RECOLOCADO tras un cobro, según su NUEVO
/// pagado_hasta: 'sf' sin fecha · 'p30' vencido >30 días ·
/// 'm30' vencido 1..30 · 'hoy' vence hoy · 'pv' vence en
/// 1..3 días · 'ad' al día. Antes todo lo que no era hoy ni
/// por-vencer caía en «Al día» — también el sin-fecha y el
/// que seguía vencido tras cobrar. PURO (salvo el reloj de
/// diasRestantes): testeable sin pantalla.
String bandaColocacionCobro(String? nuevoHasta) {
  final d = diasRestantes(nuevoHasta);
  if (d == null) return 'sf';
  if (d < -30) return 'p30';
  if (d < 0) return 'm30';
  if (d == 0) return 'hoy';
  if (d <= 3) return 'pv';
  return 'ad';
}


/// 1.50 (B4a-03): conteo cruzado del vacío por búsqueda —
/// la pestaña vacía dice cuántas coincidencias hay en las
/// DEMÁS pestañas con la misma búsqueda («hay 3 en «Al
/// día»»), para no confundir «no está aquí» con «no
/// existe». PURO.
String textoConteoCruzadoListas({
  required int pestanaActual,
  required List<int> conteosPorPestana,
}) {
  final partes = <String>[];
  for (var i = 0; i < conteosPorPestana.length; i++) {
    if (i == pestanaActual || conteosPorPestana[i] <= 0) continue;
    partes.add(
        '${conteosPorPestana[i]} en «${VistaLista.nombresPestana[i]}»');
  }
  if (partes.isEmpty) return '';
  return ' Hay ${partes.join(', ')}.';
}


/// 1.50 (B4a-06): destino del vacío de una pestaña — la
/// PRIMERA pestaña con filas buscando en círculo desde la
/// siguiente a la actual; -1 si ninguna tiene filas (el
/// vacío no ofrece un salto a otra pestaña vacía). PURO.
int pestanaDestinoVacioListas(List<int> conteos, int actual) {
  for (var paso = 1; paso < conteos.length; paso++) {
    final i = (actual + paso) % conteos.length;
    if (conteos[i] > 0) return i;
  }
  return -1;
}


/// 1.50 (B4a-10): el nombre corto del orden vigente de
/// Listas — el orden se VE junto a su icono, no vive solo
/// dentro del menú. PURO.
String etiquetaOrdenListas(String orden) => switch (orden) {
      'vencimiento' => 'Vencimiento',
      'dias' => 'Días restantes',
      _ => 'Nombre',
    };


/// 1.50 (B4a-12): ¿hay OTRO cliente con el mismo nombre
/// en la lista visible? Solo entonces la fila desambigua
/// (antes Listas desambiguaba SIEMPRE, enseñando el
/// teléfono/carnet en cada fila sin homónimo que lo
/// pidiera). PURO.
bool hayHomonimoEnLista(
    List<Map<String, dynamic>> filas, Map<String, dynamic> c) {
  final n = '${c['nombre'] ?? ''}'.trim().toLowerCase();
  if (n.isEmpty) return false;
  var vistos = 0;
  for (final f in filas) {
    if ('${f['nombre'] ?? ''}'.trim().toLowerCase() == n) {
      vistos++;
      if (vistos > 1) return true;
    }
  }
  return false;
}


/// 1.50 (B4a-15): cuántos de [filas] son AVISABLES en la
/// pasada — la misma regla de _siguienteAvisable: fuera
/// los ya avisados, la Casa, los pausados y los sin
/// teléfono. El botón de la pasada, su total y el
/// progreso cuentan SOLO avisables (antes el denominador
/// contaba como «sin avisar» a quien la pasada salta por
/// diseño). PURO.
int conteoAvisablesPasada(List<Map<String, dynamic>> filas,
    {required Set<int> avisados, required Set<int> pausados}) {
  var n = 0;
  for (final c in filas) {
    final id = (c['id'] as num?)?.toInt() ?? 0;
    if (avisados.contains(id) || pausados.contains(id)) continue;
    if (esCuentaCasa(c)) continue;
    if (telefonoEfectivoWa(c).isEmpty) continue;
    n++;
  }
  return n;
}

class VistaLista {
  final String nombre;
  final int pestana;
  final String orden;
  final String busqueda;

  const VistaLista({
    required this.nombre,
    required this.pestana,
    required this.orden,
    this.busqueda = '',
  });

  static const nombresPestana = [
    'Hoy',
    'Por vencer',
    'Atrasados -30d y sin fecha',
    'Atrasados +30d',
    'Al día',
  ];
  static const ordenes = ['nombre', 'vencimiento', 'dias'];

  String get alcance {
    final o = switch (orden) {
      'vencimiento' => 'Vencimiento',
      'dias' => 'Días restantes',
      _ => 'Nombre',
    };
    final base = '${nombresPestana[pestana]} · $o';
    return busqueda.isEmpty ? base : '$base · «$busqueda»';
  }

  bool coincideCon(
          {required int pestana,
          required String orden,
          required String busqueda}) =>
      this.pestana == pestana &&
      this.orden == orden &&
      this.busqueda == busqueda;

  Map<String, dynamic> toJson() => {
        'nombre': nombre,
        'pestana': pestana,
        'orden': orden,
        'busqueda': busqueda,
      };

  /// Null si el JSON no describe una vista válida (rangos
  /// y tipos se verifican: las preferencias se pueden
  /// corromper o venir de otra versión).
  static VistaLista? fromJson(Map<String, dynamic> j) {
    final nombre = '${j['nombre'] ?? ''}'.trim();
    final pestana = (j['pestana'] as num?)?.toInt();
    final orden = '${j['orden'] ?? ''}';
    if (nombre.isEmpty ||
        pestana == null ||
        pestana < 0 ||
        pestana >= nombresPestana.length ||
        !ordenes.contains(orden)) {
      return null;
    }
    return VistaLista(
      nombre: nombre,
      pestana: pestana,
      orden: orden,
      busqueda: '${j['busqueda'] ?? ''}',
    );
  }
}

const kVistasListasKey = 'listas_vistas_v1';
const kMaxVistasListas = 6;
/// 1.36 (136-252): memoria local de cobrados de Listas
/// que sobrevive a la visita (ver _cobradosPersistidos).
const kCobradosListasKey = 'listas_cobrados_v1';

/// 1.50 (A10-16·f): memoria de UN cliente cobrado, como
/// CADENA DE OPERACIONES independientes e idempotentes
/// — no como una pareja {antes, nuevo} que el segundo
/// cobro sin sync sobrescribía (perdiendo el `antes`
/// original y resucitando al cliente en su pestaña vieja
/// al podar). Reglas:
///  - [antes] es el pagado_hasta ORIGINAL y NUNCA se
///    sobrescribe: los cobros siguientes se AÑADEN como
///    operaciones con identidad propia.
///  - Registrar dos veces la misma operación (mismo id)
///    es un no-op (idempotencia).
///  - La poda es POR IDENTIDAD de operación: cuando el
///    espejo refleja el `nuevo` de una operación, esa y
///    las anteriores salen; las posteriores se quedan.
///  - El formato persistido es v2 ({antes, ops:[…]}) y
///    la lectura acepta también el v1 ({antes, nuevo}),
///    que migra a una única operación «legado».
class CobroPersistidoListas {
  final String? antes;
  final List<({String id, String? nuevo})> ops;

  const CobroPersistidoListas({required this.antes, required this.ops});

  /// El vencimiento vigente según la última operación.
  String? get nuevo => ops.isEmpty ? antes : ops.last.nuevo;

  factory CobroPersistidoListas.desdeJson(Map<dynamic, dynamic> v) {
    final antes = v['antes'] as String?;
    final crudas = v['ops'];
    if (crudas is List) {
      return CobroPersistidoListas(
        antes: antes,
        ops: [
          for (final o in crudas)
            if (o is Map)
              (
                id: '${o['id'] ?? ''}',
                nuevo: o['nuevo'] as String?,
              ),
        ],
      );
    }
    // Formato v1: {antes, nuevo} → una operación legado.
    final nuevoV1 = v['nuevo'] as String?;
    return CobroPersistidoListas(
      antes: antes,
      ops: nuevoV1 == null && antes == null
          ? const []
          : [(id: 'legado', nuevo: nuevoV1)],
    );
  }

  Map<String, dynamic> aJson() => {
        'antes': antes,
        'nuevo': nuevo,
        'ops': [
          for (final o in ops) {'id': o.id, 'nuevo': o.nuevo},
        ],
      };

  /// Añade un cobro como operación independiente. Si el
  /// id ya está, no cambia nada (idempotente). El
  /// [antes] original jamás se toca.
  CobroPersistidoListas registrarCobro(
      {required String opId, required String? nuevoHasta}) {
    if (ops.any((o) => o.id == opId)) return this;
    return CobroPersistidoListas(
      antes: antes,
      ops: [...ops, (id: opId, nuevo: nuevoHasta)],
    );
  }

  /// Poda por identidad contra el pagado_hasta que trae
  /// el espejo. Devuelve null si la entrada ya no debe
  /// existir (todo reflejado, o el espejo va por delante
  /// de lo conocido: la colocación persistida ya no es
  /// fiable), y la entrada recortada en caso contrario.
  CobroPersistidoListas? podarConEspejo(String? pagadoHastaEspejo) {
    if (pagadoHastaEspejo == antes) return this;
    final idx =
        ops.lastIndexWhere((o) => o.nuevo == pagadoHastaEspejo);
    if (idx < 0) return null;
    final restantes = ops.sublist(idx + 1);
    if (restantes.isEmpty) return null;
    return CobroPersistidoListas(antes: antes, ops: restantes);
  }
}

class ListasScreen extends StatefulWidget {
  /// Pestaña inicial: 0=Hoy, 1=Por vencer, 2=Atrasados <30d, 3=Atrasados +30d,
  /// 4=Al día (v1.2.1).
  final int inicial;

  /// 1.32 «Mostrador Táctico»: embebida = vista del Pilar 2
  /// (Clientes) — sin su AppBar; la TabBar de vencimientos
  /// baja al cuerpo (patrón de ActividadScreen en el Centro
  /// de control).
  final bool embebida;

  /// 1.35 (corrección E3, C5-02): aviso de «los datos
  /// cambiaron» para el contenedor: se invoca tras marcar
  /// o desmarcar un avisado en local, tras cobrar y al
  /// volver de la ficha. El pilar lo usa para recontar la
  /// insignia de Vencimientos al momento — sin esto, la
  /// insignia seguía prometiendo trabajo ya hecho hasta
  /// que la sync quedara en reposo.
  final VoidCallback? alCambiarDatos;
  const ListasScreen(
      {super.key,
      this.inicial = 0,
      this.embebida = false,
      this.alCambiarDatos});
  @override
  State<ListasScreen> createState() => _ListasScreenState();
}

class _ListasScreenState extends State<ListasScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tab;
  // 1.24 Bloque 4: anti-doble-toque síncrono del cobro rápido.
  bool _pagoEnCurso = false;
  List<Map<String, dynamic>> _hoy = [];
  List<Map<String, dynamic>> _menos30 = [];
  List<Map<String, dynamic>> _mas30 = [];
  List<Map<String, dynamic>> _porVencer = [];
  List<Map<String, dynamic>> _alDia = []; // v1.2.1
  // 1.25 T46: estimado por cobrar de cada pestaña de
  // atrasados (una mensualidad por cliente, con su tarifa
  // real vía precioCobroParaCliente — la misma fuente que
  // «Vencidos por cobrar»).
  double _estimadoMenos30 = 0;
  double _estimadoMas30 = 0;
  // F2G-14 (122-02): el estimado por cobrar existe en TODAS
  // las pestañas de cobro, no solo en las de atrasados.
  double _estimadoHoy = 0;
  double _estimadoPorVencer = 0;
  String _orden = 'nombre'; // nombre | vencimiento | dias
  // 16/25: buscador dentro de Listas (nombre o teléfono).
  String _busqueda = '';
  final _busquedaCtrl = TextEditingController();
  // 1.35 (CAMPO-3, corrección de la reconciliación §3.3):
  // la pila propia de esta pantalla (sub-pestañas cuando
  // va embebida + buscador con su menú de orden + fila de
  // vistas) se PLIEGA al bajar por la lista y vuelve al
  // subir o al llegar arriba — el mismo patrón de la
  // cabecera de Suplementos. CAMPO-13 ya había plegado
  // las acciones del PILAR y suprimido la banda duplicada;
  // faltaba esta pila, que es la que Jc midió ocupando
  // más de la mitad de la pantalla (campo nº 3 y nº 13).
  // El botón «Avisar a los N sin avisar» de las pestañas
  // de cobro se recoge con la misma señal (ver _lista).
  bool _pilaVisible = true;

  /// El pliegue de la pila según el scroll de cualquiera
  /// de las listas: bajar la pliega; subir la despliega
  /// (y volver arriba ES subir: llega desplegada). Solo
  /// reacciona al scroll VERTICAL (el gesto horizontal
  /// entre pestañas no pliega nada). El listener vive
  /// DENTRO del RefrescoIron de cada lista (ver _lista):
  /// el RefreshIndicator se queda las notificaciones que
  /// procesa y un listener fuera nunca las vería — la
  /// misma razón que en Suplementos.
  bool _alDesplazarLista(UserScrollNotification n) {
    final eje = n.metrics.axisDirection;
    if (eje != AxisDirection.down && eje != AxisDirection.up) {
      return false;
    }
    final bool debe;
    if (n.direction == ScrollDirection.reverse) {
      debe = false;
    } else if (n.direction == ScrollDirection.forward) {
      debe = true;
    } else {
      return false;
    }
    if (debe != _pilaVisible && mounted) {
      setState(() => _pilaVisible = debe);
    }
    return false;
  }
  // D-08 (1.21): visibles memoizados (antes _visibles() corría
  // 5× por build, ordenando y filtrando todo en cada tecla) y
  // avisados precargados (antes un FutureBuilder por fila).
  List<Map<String, dynamic>> _visHoy = [];
  List<Map<String, dynamic>> _visMenos30 = [];
  // 1.25 T09: los SIN FECHA (nunca pagaron) salen de
  // «Atrasados -30d» a un grupo propio al final de la
  // pestaña, con posición fija sea cual sea el orden.
  List<Map<String, dynamic>> _sinFecha = [];
  List<Map<String, dynamic>> _visSinFecha = [];
  List<Map<String, dynamic>> _visMas30 = [];
  List<Map<String, dynamic>> _visPorVencer = [];
  List<Map<String, dynamic>> _visAlDia = [];
  Set<int> _avisados = {};
  // 1.25 T116 (F1-26): cuándo se avisó a cada vigente,
  // para el chip de texto de la fila.
  Map<int, DateTime> _avisadoEl = {};
  // 1.34 Campo 2 (P-5): conteos de avisados por pestaña
  // MEMOIZADOS. Antes cada _lista() del build copiaba su
  // lista ([...rows, ...?cola]) y la escaneaba O(n) contra
  // _avisados — ×5 pestañas en cada reconstrucción. Ahora
  // se calculan al recalcular los visibles y al marcar/
  // desmarcar un aviso (las dos únicas mutaciones).
  int _avisHoy = 0;
  int _avisPorVencer = 0;
  int _avisMenos30 = 0;
  int _avisMas30 = 0;
  int _avisAlDia = 0;

  int _contarAvisados(List<Map<String, dynamic>> l) => l
      .where((c) => _avisados.contains((c['id'] as num?)?.toInt() ?? 0))
      .length;

  void _refrescarConteosAvisados() {
    _avisHoy = _contarAvisados(_visHoy);
    _avisPorVencer = _contarAvisados(_visPorVencer);
    _avisMenos30 =
        _contarAvisados(_visMenos30) + _contarAvisados(_visSinFecha);
    _avisMas30 = _contarAvisados(_visMas30);
    _avisAlDia = _contarAvisados(_visAlDia);
  }
  // 1.25 T116 (F1-24): hasta que el usuario elija orden a
  // mano, cada pestaña usa SU defecto (urgencia en las de
  // trabajo, nombre en «Al día»).
  // 1.36 (136-246): el orden manual es POR PESTAÑA — antes
  // un solo booleano lo apagaba todo para siempre y el
  // defecto de cada pestaña moría en silencio para toda la
  // sesión. Aquí vive el orden elegido a mano en cada
  // pestaña; el menú de orden ofrece además «Defecto de la
  // pestaña», que lo restaura.
  final Map<int, String> _ordenManualPorPestana = {};

  String _defectoOrden(int pestana) => pestana == 4 ? 'nombre' : 'dias';
  // 1.25 Panel 12: vistas guardadas (SharedPreferences).
  List<VistaLista> _vistas = [];
  // 1.25 Panel 14: la última carga falló — los vacíos de
  // las pestañas deben decir ESO, no «nadie vence».
  bool _falloCarga = false;
  // 1.28 (M4-A2): estado «cargando» honesto — hasta que la
  // primera foto del espejo aterriza, la pantalla enseña el
  // esqueleto y NO afirma «Todo al día» con pestañas en (0).
  bool _cargando = true;
  // A10-17·f: recarga en curso con la lista anterior
  // visible (indicador fino sobre las pestañas).
  bool _recargando = false;
  // 1.28 (M4-A2): generación de carga — una carga vieja que
  // termina tarde no pinta su foto sobre una más nueva.
  int _cargaGen = 0;
  // 1.28 (M4-A2): precios y tarifas especiales de la foto
  // vigente, para recalcular los estimados SÍNCRONOS sobre
  // los visibles cada vez que cambia la búsqueda.
  Map<String, double> _preciosFoto = {};
  Map<int, Map<String, dynamic>> _especialesFoto = {};
  // 1.28 (M4-C6): cobros hechos EN ESTA VISITA que el
  // espejo aún no refleja (la op nace con retención de
  // Deshacer y sube después): sin esta memoria, la recarga
  // inmediata resucitaba al cliente en su pestaña y el
  // cobro no «se veía» cobrado. La fila sale animada y no
  // vuelve en esta visita; al reabrir la pantalla manda
  // el espejo (ya sincronizado).
  final Set<int> _cobradosSesion = {};
  // 1.36 (136-252): la memoria de cobrados SOBREVIVE a la
  // visita — se persiste en este teléfono (SharedPreferences,
  // clave de abajo) como {id: {antes, nuevo}}: al recargar,
  // un cobrado cuyo espejo aún trae el pagado_hasta ANTERIOR
  // sigue fuera de las pestañas de atraso y colocado según
  // su NUEVO vencimiento; en cuanto el espejo refleja el
  // cobro (pagado_hasta distinto del anterior), la entrada
  // se poda sola. Es local y segura: no crea sincronización
  // y caduca con el propio dato. LÍMITE DECLARADO (136-252):
  // la marca «avisado» y esta memoria viven SOLO en este
  // teléfono — no viajan al resto del equipo; quien avise o
  // cobre desde otro aparato no deja rastro aquí.
  final Map<int, CobroPersistidoListas> _cobradosPersistidos = {};
  // El nuevo pagado_hasta del cobro en curso (del payload
  // del diálogo, la misma cifra del Preview), para colocar
  // al cliente en su pestaña al completar la salida.
  final Map<int, String?> _nuevoHastaCobro = {};
  // La fila que está saliendo ahora mismo (una sola: el
  // cobro rápido ya tiene su guarda anti-doble-toque).
  int? _saliendoCobroId;
  // 1.36 (136-241): clientes en pausa en curso, para pasar
  // `enPausa` a la fila (su chip y su anillo dicen pausa).
  // En el teléfono del entrenador el conjunto viene vacío
  // por diseño (espejo de congelaciones solo-dueño): la
  // señal queda cableada y pinta donde el dato existe.
  Set<int> _pausados = {};
  // 1.50 (B4a-05): la última carga no pudo verificar las
  // pausas: franja persistente con reintento.
  bool _pausasSinVerificar = false;

  /// 1.28 (M4-A2/R3M4-H5): estimado SÍNCRONO de una lista
  /// con las tarifas ya resueltas EN LOTE — antes cada
  /// cliente disparaba su propia resolución de tarifa, que
  /// recargaba TODAS las tarifas por llamada (N lecturas
  /// completas para N clientes).
  double _estimadoDe(List<Map<String, dynamic>> lista) {
    var total = 0.0;
    for (final c in lista) {
      final especial =
          _especialesFoto[(c['id'] as num?)?.toInt()];
      // 1.36 (136-236) + 1.39 (G-B-08): si el cliente tiene
      // tarifa especial, el estimado usa SU método, derivado
      // de qué monto trae la fila (la especial no tiene clave
      // `metodo`: ver metodoEstimadoDeEspecial). Sin especial
      // rige la convención declarada en la cabecera
      // («una mensualidad en efectivo de cada uno»).
      total += precioCobroConEspecial(
        cliente: c,
        periodo: 'mensual',
        metodo: metodoEstimadoDeEspecial(especial),
        precios: _preciosFoto,
        especial: especial,
      ).monto;
    }
    return total;
  }

  void _recalcularVisibles() {
    final consulta = prepararConsultaListas(_busqueda);
    _visHoy = _visibles(_hoy, consulta);
    _visMenos30 = _visibles(_menos30, consulta);
    // T09: el grupo sin fecha NO pasa por _ordenar (su
    // posición es fija: al final; dentro, por nombre) pero
    // SÍ por la búsqueda (T10: lo que se ve es lo que hay).
    _visSinFecha = _sinFecha
        .where((c) => coincideConConsultaListas(c, consulta))
        .toList();
    _visMas30 = _visibles(_mas30, consulta);
    _visPorVencer = _visibles(_porVencer, consulta);
    _visAlDia = _visibles(_alDia, consulta);
    // 1.28 (M4-A2/R1M4-M3): el estimado de la cabecera se
    // calcula sobre los VISIBLES de la pestaña — antes era
    // el total sin filtrar mientras la cabecera contaba
    // solo los visibles, y con búsqueda activa las dos
    // cifras no cuadraban.
    // Corrección A1-D5: la pestaña «Atrasados -30d» cuenta y
    // muestra TAMBIÉN el grupo sin fecha (contador de la
    // pestaña y cola del cuerpo), así que su estimado suma
    // ambos grupos: antes los sin-fecha no aportaban ni un
    // peso al «≈ por cobrar» de su propia pestaña.
    _estimadoMenos30 = _estimadoDe([..._visMenos30, ..._visSinFecha]);
    _estimadoMas30 = _estimadoDe(_visMas30);
    _estimadoHoy = _estimadoDe(_visHoy);
    _estimadoPorVencer = _estimadoDe(_visPorVencer);
    // P-5: los conteos de avisados se fijan aquí, no en
    // cada build de _lista().
    _refrescarConteosAvisados();
  }

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    _tab.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    FadeEntrada.reiniciarVentana(); // T3: ventana de cascada
    _tab = TabController(
        length: 5, vsync: this, initialIndex: widget.inicial);
    // 1.25 T116 (F1-24): el defecto de orden depende de la
    // pestaña — en las de deuda manda la urgencia («Días
    // restantes»: el más atrasado primero); «Nombre» solo
    // es el defecto de «Al día». Si el usuario elige otro
    // orden en el desplegable, su elección manda en todas.
    _orden = _defectoOrden(widget.inicial);
    _tab.addListener(() {
      if (!mounted) return;
      // 1.36 (136-259): cambiar de sub-pestaña da la misma
      // respuesta háptica que cambiar de segmento en el
      // pilar que contiene a esta pantalla.
      if (_tab.indexIsChanging) Tacto.seleccion();
      // 1.36 (136-246): al llegar a una pestaña manda SU
      // orden: el manual si lo tiene, su defecto si no.
      final nuevo =
          _ordenManualPorPestana[_tab.index] ?? _defectoOrden(_tab.index);
      if (nuevo != _orden) {
        setState(() {
          _orden = nuevo;
          _recalcularVisibles();
        });
      }
    });
    _cargar();
    _cargarVistas();
  }

  Future<void> _cargarVistas() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final crudas = prefs.getStringList(kVistasListasKey) ?? [];
      final vistas = <VistaLista>[];
      for (final t in crudas) {
        try {
          final v = VistaLista.fromJson(
              Map<String, dynamic>.from(jsonDecode(t) as Map));
          if (v != null) vistas.add(v);
        } catch (_) {
          // Una vista corrupta no tumba a las demás.
        }
      }
      // Autoauditoría 1.25: el tope también manda al
      // cargar (preferencias escritas por otra versión
      // o a mano no dejan el guardado bloqueado).
      if (vistas.length > kMaxVistasListas) {
        vistas.removeRange(kMaxVistasListas, vistas.length);
      }
      if (!mounted) return;
      setState(() => _vistas = vistas);
    } catch (_) {
      // Sin preferencias, Listas funciona como siempre.
    }
  }

  /// P-GES-38: devuelve éxito/fracaso para que quien muta
  /// `_vistas` pueda hacer rollback si no se persistió.
  Future<bool> _persistirVistas() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(kVistasListasKey,
          [for (final v in _vistas) jsonEncode(v.toJson())]);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Aplica una vista guardada: pestaña, orden (manual
  /// DE ESA PESTAÑA: manda sobre su defecto, 136-246) y
  /// búsqueda.
  void _aplicarVista(VistaLista v) {
    setState(() {
      _ordenManualPorPestana[v.pestana] = v.orden;
      _orden = v.orden;
      _busqueda = v.busqueda;
      _busquedaCtrl.text = v.busqueda;
      _recalcularVisibles();
    });
    if (_tab.index != v.pestana) _tab.animateTo(v.pestana);
  }

  Future<void> _guardarVistaActual() async {
    if (_vistas.length >= kMaxVistasListas) {
      mostrarSnack(context,
          'Ya hay $kMaxVistasListas vistas guardadas; quita una primero',
          significado: SignificadoChip.alerta);
      return;
    }
    // 1.36 (136-255): duplicado exacto de alcance — la
    // misma pestaña+orden+búsqueda ya guardada no se
    // guarda dos veces (coincideCon existía y no se usaba
    // al guardar).
    if (_vistas.any((v) => v.coincideCon(
        pestana: _tab.index, orden: _orden, busqueda: _busqueda))) {
      mostrarSnack(context, 'Esa vista ya está guardada',
          significado: SignificadoChip.alerta);
      return;
    }
    final nombre = await showDialog<String>(
      context: context,
      builder: (_) => const _DialogoNombreVista(),
    );
    if (nombre == null || nombre.trim().isEmpty || !mounted) return;
    // 1.36 (136-255): tampoco dos vistas con el mismo
    // nombre — los chips se leerían idénticos.
    if (_vistas.any(
        (v) => v.nombre.toLowerCase() == nombre.trim().toLowerCase())) {
      mostrarSnack(context, 'Ya hay una vista con ese nombre',
          significado: SignificadoChip.alerta);
      return;
    }
    final vistasAntes = _vistas;
    setState(() {
      _vistas = [
        ..._vistas,
        VistaLista(
          nombre: nombre.trim(),
          pestana: _tab.index,
          orden: _orden,
          busqueda: _busqueda,
        ),
      ];
    });
    // P-GES-38: sin persistencia no hay éxito anunciado: rollback.
    if (!await _persistirVistas()) {
      if (!mounted) return;
      setState(() => _vistas = vistasAntes);
      mostrarSnack(context, 'No se pudo guardar la vista',
          significado: SignificadoChip.error);
      return;
    }
    if (!mounted) return;
    mostrarSnack(context, 'Vista «${nombre.trim()}» guardada',
        significado: SignificadoChip.exito);
  }

  Future<void> _quitarVista(VistaLista v) async {
    // 1.35 (UI-12, oleada 1): confirmación de la casa.
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Quitar vista',
      mensaje: '¿Quitar la vista «${v.nombre}» (${v.alcance})?',
      aceptar: 'Quitar',
    );
    if (!ok || !mounted) return;
    final vistasAntes = _vistas;
    setState(() => _vistas = _vistas.where((x) => x != v).toList());
    // P-GES-38: rollback si la baja no se persistió.
    if (!await _persistirVistas() && mounted) {
      setState(() => _vistas = vistasAntes);
    }
  }

  /// La fila de chips de vistas (Panel 12): cada chip dice
  /// su alcance; la ✕ lo quita; el último guarda la actual.
  /// 1.36 (136-257): sin vistas guardadas la fila NO ocupa
  /// sitio permanente — queda solo el acceso plegado (un
  /// botón de texto «Guardar vista»); la fila de chips
  /// nace con la primera vista.
  /// 1.36 (136-242): la fila scrollea con la pista de la
  /// casa (ScrollHorizontalConPista), no con un scroll
  /// crudo. 1.36 (136-256): los chips tocan a 48 dp
  /// (materialTapTargetSize padded, el patrón UI-24).
  /// 1.36 (136-255): a cupo lleno, «Guardar vista» queda
  /// deshabilitado en vez de responder solo con un snack.
  Widget _filaVistas() {
    if (_vistas.isEmpty) {
      // F2G-16 (122-03): «Guardar vista» con la MISMA forma y
      // el MISMO padding haya vistas o no (ActionChip en ambos).
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Align(
          alignment: Alignment.centerLeft,
          child: ActionChip(
            materialTapTargetSize: MaterialTapTargetSize.padded,
            avatar: const Icon(Icons.bookmark_add_rounded, size: 18),
            label: const Text('Guardar vista'),
            onPressed: _guardarVistaActual,
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: ScrollHorizontalConPista(
        colorFondo: Theme.of(context).scaffoldBackgroundColor,
        child: Row(
          children: [
            for (final v in _vistas) ...[
              // 1.36 H-B2 (136-586): el nombre largo se corta
              // con ellipsis y el alcance completo vive en el
              // tooltip (antes el chip crecía sin límite).
              InputChip(
                materialTapTargetSize: MaterialTapTargetSize.padded,
                label: Tooltip(
                  message: '${v.nombre} · ${v.alcance}',
                  child: ConstrainedBox(
                    // F2G-16 (122-04): el alcance se lee en el
                    // propio chip, no solo en un tooltip.
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: Text('${v.nombre} · ${v.alcance}',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
                selected: v.coincideCon(
                    pestana: _tab.index,
                    orden: _orden,
                    busqueda: _busqueda),
                onPressed: () => _aplicarVista(v),
                onDeleted: () => _quitarVista(v),
              ),
              const SizedBox(width: 8),
            ],
            ActionChip(
              materialTapTargetSize: MaterialTapTargetSize.padded,
              avatar: const Icon(Icons.bookmark_add_rounded, size: 18),
              // 1.50 (B4a-10): al cupo, el botón ya no
              // muere en silencio (136-255 lo apagaba sin
              // decir por qué): la etiqueta dice «6/6» y
              // el toque explica cómo liberar hueco.
              label: Text(_vistas.length >= kMaxVistasListas
                  ? 'Guardar vista · ${_vistas.length}/$kMaxVistasListas'
                  : 'Guardar vista'),
              onPressed: _vistas.length >= kMaxVistasListas
                  ? () => mostrarSnack(context,
                      'Ya hay $kMaxVistasListas vistas guardadas: '
                      'quita una (su ✕) para guardar otra.',
                      significado: SignificadoChip.alerta)
                  : _guardarVistaActual,
            ),
          ],
        ),
      ),
    );
  }

  /// 1.25 Panel 14: envoltorio de la carga — si la lectura
  /// del espejo falla, la pantalla lo DECLARA (causa «no se
  /// pudo cargar» con Reintentar) en vez de pintar cinco
  /// vacíos falsos de «nadie vence».
  Future<void> _cargar() async {
    // 1.28 (M4-A2): cada carga nace con su generación; si
    // otra carga la supera, la vieja no pinta ni marca fallo.
    final gen = ++_cargaGen;
    // 1.50 (A10-17·f): en las RECARGAS la última lista
    // válida se queda VISIBLE (no vuelve el esqueleto) y
    // solo se marca el indicador de carga; el resultado
    // se aplica únicamente si esta generación sigue
    // vigente al terminar.
    if (mounted && !_cargando && !_recargando) {
      setState(() => _recargando = true);
    }
    try {
      await _cargarInterno(gen);
      if (_falloCarga && mounted && gen == _cargaGen) {
        setState(() => _falloCarga = false);
      }
    } catch (_) {
      if (mounted && gen == _cargaGen) {
        setState(() {
          _falloCarga = true;
          _cargando = false;
        });
      }
    } finally {
      if (mounted && gen == _cargaGen && _recargando) {
        setState(() => _recargando = false);
      }
    }
  }

  Future<void> _cargarInterno(int gen) async {
    // 1.28 (M4-A2/R1M4-A2 + R3M4-H5): UNA sola foto del
    // espejo — el padrón activo se lee una vez y se comparte
    // (activosPre) en las cinco derivaciones; antes cada
    // pestaña releía el padrón entero y, sin guarda de
    // generación, un cobro o un pull a mitad de carga dejaba
    // pintar la foto vieja sobre la nueva.
    final activos = await clientesActivos();
    final h = await vencenHoy(activosPre: activos);
    final m30crudo =
        await atrasados(masDe30: false, activosPre: activos);
    // 1.25 T09: atrasados(masDe30:false) incluye a los sin
    // pagado_hasta (nunca pagaron); aquí se separan: no son
    // «atrasados de hace X días», son otro grupo.
    final m30 = m30crudo
        .where((c) => c['pagado_hasta'] != null)
        .toList();
    final sinFecha = m30crudo
        .where((c) => c['pagado_hasta'] == null)
        .toList()
      ..sort(compararPorNombre);
    final p30 = await atrasados(masDe30: true, activosPre: activos);
    // 20×20 (S02-122): la pestaña «Por vencer» se puebla
    // con la ventana de la casa (7 días), no con la
    // excepción de 3 que Listas arrastraba desde 1.25.
    final pv =
        await porVencer(dias: kVentanaPorVencerDias, activosPre: activos);
    // 1.25 T03: la pestaña usa la variante SIN los de hoy
    // ni los por vencer (clientesAlDia a secas es el
    // predicado de acceso y los incluye: duplicaba).
    final ad = await clientesAlDiaPestana(activosPre: activos);
    if (!mounted || gen != _cargaGen) return;
    // Cliente protegido (2026-10-26, Protegido 2 H6): estas listas
    // muestran teléfono y botón de WhatsApp; un no-dueño no ve
    // protegidos en ninguna.
    List<Map<String, dynamic>> sinProtegidos(
        List<Map<String, dynamic>> l) =>
        l
            .where((c) =>
                !esVistaProtegida(c) &&
                // 1.28 (M4-C6): lo cobrado en esta visita no
                // resucita en la recarga aunque el espejo
                // aún no refleje el cobro.
                !_cobradosSesion
                    .contains((c['id'] as num?)?.toInt() ?? -1))
            .toList();
    // 1.25 T02: solo las marcas del vencimiento ACTUAL —
    // una marca de un vencimiento anterior no esconde al
    // cliente de la lista de por avisar.
    final avisados =
        await LocalDb.instance.avisadosVigentesConFecha();
    // 1.25 T46: estimados de las pestañas de atrasados.
    // 1.28 (M4-A2): precios una vez y tarifas resueltas EN
    // LOTE; el estimado se deriva de los visibles en
    // _recalcularVisibles (síncrono).
    final pr = await preciosVigentes();
    final especiales = await tarifasActivasPorCliente('mensual');
    // 1.36 (136-241): el conjunto de pausados en curso,
    // para la señal `enPausa` de la fila.
    // F1E-23: triestado — con el espejo ilegible la señal
    // queda SIN VERIFICAR y la carga lo dice, en vez de
    // pintar «nadie en pausa» como un hecho.
    final pausadosR = await CongelacionesService.instance
        .idsCongeladosEnCurso(ahoraHabana());
    final pausados = pausadosR.datos;
    if (!pausadosR.ok && mounted && gen == _cargaGen) {
      // A10-17·f: el snack de pausas solo lo muestra la
      // generación VIGENTE y con la pantalla montada —
      // una carga superada no avisa de un estado que ya
      // no pinta.
      mostrarSnack(
          context,
          'Las pausas por congelación quedaron sin '
          'verificar en esta carga (fallo de lectura '
          'local).',
          significado: SignificadoChip.alerta);
    }
    // 1.36 (136-252): cobrados persistidos de visitas
    // anteriores — siguen colocados según su nuevo
    // vencimiento mientras el espejo traiga el ANTERIOR;
    // cuando el espejo ya refleja el cobro, se podan.
    await _cargarCobradosPersistidos();
    final colocados = <String, List<Map<String, dynamic>>>{
      'hoy': [],
      'pv': [],
      'ad': [],
      'm30': [],
      'sf': [],
      'p30': [],
    };
    var podados = false;
    for (final e in _cobradosPersistidos.entries.toList()) {
      Map<String, dynamic>? fila;
      for (final c in activos) {
        if ((c['id'] as num?)?.toInt() == e.key) {
          fila = c;
          break;
        }
      }
      // A10-16·f: poda POR IDENTIDAD de operación contra
      // el pagado_hasta del espejo (ver podarConEspejo):
      // null = la entrada muere; recortada = salen solo
      // las operaciones ya reflejadas.
      final trasPoda = fila == null
          ? null
          : e.value.podarConEspejo(fila['pagado_hasta'] as String?);
      if (trasPoda == null) {
        // 1.39 (G1-03, nº72 del consolidado): la poda también
        // saca al cliente de _cobradosSesion — el espejo ya
        // refleja el cobro y, sin esto, sinProtegidos lo
        // seguía excluyendo de TODAS las pestañas: el cobrado
        // «desaparecía» al sincronizar.
        _cobradosPersistidos.remove(e.key);
        _cobradosSesion.remove(e.key);
        podados = true;
        continue;
      }
      if (trasPoda.ops.length != e.value.ops.length) {
        _cobradosPersistidos[e.key] = trasPoda;
        podados = true;
      }
      _cobradosSesion.add(e.key);
      if (esVistaProtegida(fila!)) continue;
      final copia = Map<String, dynamic>.of(fila)
        ..['pagado_hasta'] = trasPoda.nuevo;
      // 1.39 (G1-03): la clasificación es la de las bandas de
      // la pantalla, no «todo lo demás a Al día» (ver
      // bandaColocacionCobro).
      colocados[bandaColocacionCobro(trasPoda.nuevo)]!.add(copia);
    }
    // 1.39 (G1-03): ni mutar-persistir antes de la guarda de
    // generación — una carga superada no persiste su poda
    // sobre el estado de la carga vigente.
    if (!mounted || gen != _cargaGen) return;
    if (podados) await _persistirCobrados();
    if (!mounted || gen != _cargaGen) return;
    setState(() {
      _pausados = pausados;
      _pausasSinVerificar = !pausadosR.ok;
      _hoy = [...sinProtegidos(h), ...colocados['hoy']!];
      _menos30 = [...sinProtegidos(m30), ...colocados['m30']!];
      _sinFecha = [...sinProtegidos(sinFecha), ...colocados['sf']!];
      _mas30 = [...sinProtegidos(p30), ...colocados['p30']!];
      _porVencer = [...sinProtegidos(pv), ...colocados['pv']!];
      _alDia = [...sinProtegidos(ad), ...colocados['ad']!];
      _preciosFoto = pr;
      _especialesFoto = especiales;
      // Yunque 3 (K5-4, latente cazado por su test):
      // avisadosVigentesConFecha devuelve const {} cuando no
      // hay avisados — asignarlo tal cual dejaba _avisadoEl
      // INMODIFICABLE y la primera marca del ciclo reventaba
      // en el setState de _avisarEnCadena (la marca de BD ya
      // había quedado persistida). Copia mutable siempre.
      _avisadoEl = Map<int, DateTime>.of(avisados);
      _avisados = avisados.keys.toSet();
      _cargando = false;
      _recalcularVisibles();
    });
  }

  /// 1.36 (136-252): lee la memoria local de cobrados
  /// persistida (ver kCobradosListasKey). Un fallo de
  /// lectura deja la memoria vacía: Listas funciona como
  /// siempre, solo sin la persistencia entre visitas.
  Future<void> _cargarCobradosPersistidos() async {
    _cobradosPersistidos.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      final crudo = prefs.getString(kCobradosListasKey);
      if (crudo == null || crudo.isEmpty) return;
      final mapa = Map<String, dynamic>.from(jsonDecode(crudo) as Map);
      // 20×20 T2 · S02-79: lo ilegible ya no se descarta
      // en silencio — se CUENTA y queda en bitácora (el
      // parser no se endurece: qué historial es válido es
      // dato de dinero, no presentación; pero la pérdida
      // deja de ser invisible).
      var descartadas = 0;
      for (final e in mapa.entries) {
        final id = int.tryParse(e.key);
        final v = e.value;
        if (id == null || v is! Map) {
          descartadas++;
          continue;
        }
        // A10-16·f: lectura v2 y MIGRACIÓN del v1.
        final leido = CobroPersistidoListas.desdeJson(v);
        final crudas = v['ops'];
        if (crudas is List) {
          descartadas += crudas.length - leido.ops.length;
          descartadas +=
              leido.ops.where((o) => o.id.isEmpty).length;
        }
        _cobradosPersistidos[id] = leido;
      }
      if (descartadas > 0) {
        AppLog.error('listas', 'cobrados_persistidos_descartes',
            d: '$descartadas piezas del historial de cobros '
                'ilegibles o sin id al leer la memoria local');
      }
    } catch (e) {
      AppLog.error('listas', 'cobrados_persistidos_lectura_fallo', d: '$e');
    }
  }

  Future<void> _persistirCobrados() async {
    final crudo = jsonEncode({
      for (final e in _cobradosPersistidos.entries)
        '${e.key}': e.value.aJson(),
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      // A10-26·f: el bool de setString ya no se ignora —
      // un false se reintenta una vez y, si persiste, se
      // loguea (antes el fallo era invisible).
      var ok = await prefs.setString(kCobradosListasKey, crudo);
      if (!ok) ok = await prefs.setString(kCobradosListasKey, crudo);
      if (!ok) {
        AppLog.error('listas', 'cobrados_persistidos_escritura_fallo',
            d: 'setString devolvió false dos veces');
      }
    } catch (e) {
      AppLog.error('listas', 'cobrados_persistidos_escritura_fallo', d: '$e');
    }
  }

  /// Ordena una lista según el criterio elegido (punto 26).
  List<Map<String, dynamic>> _ordenar(
      List<Map<String, dynamic>> rows) {
    final r = [...rows];
    switch (_orden) {
      case 'vencimiento':
        r.sort((a, b) {
          final c = '${a['pagado_hasta'] ?? ''}'
              .compareTo('${b['pagado_hasta'] ?? ''}');
          return c != 0
              ? c
              : compararPorNombre(a, b);
        });
        break;
      case 'dias':
        r.sort((a, b) {
          final da =
              diasRestantes(a['pagado_hasta'] as String?) ?? 999999;
          final db =
              diasRestantes(b['pagado_hasta'] as String?) ?? 999999;
          final c = da.compareTo(db);
          return c != 0
              ? c
              : compararPorNombre(a, b);
        });
        break;
      default:
        r.sort(compararPorNombre);
    }
    return r;
  }

  /// 16/25: lista ordenada y filtrada por la búsqueda (aplica a
  /// las 5 pestañas por igual).
  List<Map<String, dynamic>> _visibles(
      List<Map<String, dynamic>> rows,
      [ConsultaBusquedaListas? consulta]) {
    // A10-01·f: filtrar ANTES de ordenar (antes se ordenaba
    // la lista entera para descartar la mayoría) y con la
    // consulta preparada una sola vez.
    final con = consulta ?? prepararConsultaListas(_busqueda);
    return _ordenar(rows
        .where((c) => coincideConConsultaListas(c, con))
        .toList());
  }

  Future<void> _pagoRapido(Map<String, dynamic> c) async {
    // 1.24 Bloque 4: anti-doble-toque síncrono.
    if (_pagoEnCurso) return;
    _pagoEnCurso = true;
    try {
      await _pagoRapidoFlujo(c);
    } finally {
      _pagoEnCurso = false;
    }
  }

  Future<void> _pagoRapidoFlujo(Map<String, dynamic> c) async {
    // 1.24 Bloque 3: permiso operativo al tocar.
    if (!await permisoOperativoOkConRefresco(
        context, () => PermisosEntrenador().canCobrarPagos, 'cobrar pagos')) {
      return;
    }
    // Bloque 1 (Argón AMARILLO): Casa no paga mensualidad, y el
    // «cobro en 2 toques» ya no existe: todo cobro pasa por el
    // Preview obligatorio + Recibo con Deshacer, sin excepciones.
    if (await mostrarBloqueoCasa(context, c)) return;
    if (!mounted) return;
    final payload = await pagoDialogo(context, c);
    if (payload == null || !mounted) return;
    final resultadoCobro = await cobrarConPreviewYRecibo(
      context: context,
      nombreCliente: '${c['nombre'] ?? ''}',
      payload: payload,
    );
    if (!mounted) return;
    if (resultadoCobro == ResultadoCobro.deshecho) {
      mostrarSnack(context, 'Cobro deshecho', significado: SignificadoChip.exito);
      _cargar();
    } else if (resultadoCobro == ResultadoCobro.guardado) {
      // 1.28 (M4-C6): el cobro SE VE — la fila se marca
      // «Cobrado» y sale animada de su pestaña (la
      // cabecera descuenta con su contador animado al
      // completar la salida). Sin recarga inmediata: el
      // espejo aún no trae el cobro y la fila resucitaría.
      // 1.36 (136-253/252): se guarda el nuevo vencimiento
      // del payload (la cifra del Preview) y el anterior,
      // para colocar al cliente en la pestaña de su nuevo
      // estado al completar la salida y persistir la
      // memoria del cobro entre visitas.
      final id = (c['id'] as num?)?.toInt() ?? 0;
      if (id > 0) {
        _nuevoHastaCobro[id] = payload['pagado_hasta'] as String?;
        // A10-16·f: cada cobro es una OPERACIÓN nueva con
        // identidad propia que se AÑADE a la cadena del
        // cliente; el `antes` ORIGINAL nunca se sobrescribe
        // (antes el segundo cobro sin sync lo pisaba con el
        // nuevo del primero y la poda resucitaba al cliente
        // en su pestaña vieja).
        final previa = _cobradosPersistidos[id];
        final opId =
            'cobro-${ahoraHabana().toIso8601String()}-$id';
        _cobradosPersistidos[id] = (previa ??
                CobroPersistidoListas(
                  antes: c['pagado_hasta'] as String?,
                  ops: const [],
                ))
            .registrarCobro(
                opId: opId,
                nuevoHasta: payload['pagado_hasta'] as String?);
        // P-GES-38: se persiste ANTES de animar la salida del
        // cobro (antes la persistencia llegaba al completar la
        // animación y un cierre entre medias la perdía).
        await _persistirCobrados();
        if (!mounted) return;
        setState(() => _saliendoCobroId = id);
      } else {
        _cargar();
      }
    } else {
      _cargar();
    }
    SyncEngine.instance.pushEnSegundoPlano();
    // E3 (C5-02): el cobro saca al cliente de los
    // atrasados: la insignia del contenedor se recuenta ya.
    widget.alCambiarDatos?.call();
  }

  /// 1.28 (M4-C6): la animación de salida terminó — el
  /// cliente sale de todas las listas en memoria y queda
  /// en la memoria de la visita (ver _cobradosSesion).
  /// 1.36 (136-253): no desaparece de la pantalla — entra
  /// en la pestaña de su NUEVO vencimiento (hoy si vence
  /// hoy, «Por vencer» si cae en la ventana de 3 días y
  /// «Al día» en lo demás), con la fila actualizada al
  /// nuevo pagado_hasta del cobro. Cobrar desde la propia
  /// «Al día» ya no lo borra hasta la próxima recarga.
  /// 1.36 (136-252): la memoria se persiste (ver
  /// _cobradosPersistidos) para sobrevivir a la visita.
  void _completarSalidaCobro(int id) {
    if (!mounted) return;
    Map<String, dynamic>? filaPrevia;
    for (final l in [_hoy, _menos30, _sinFecha, _mas30, _porVencer, _alDia]) {
      for (final c in l) {
        if (((c['id'] as num?)?.toInt() ?? -1) == id) filaPrevia = c;
      }
    }
    final previo = filaPrevia;
    setState(() {
      _cobradosSesion.add(id);
      bool noEs(Map<String, dynamic> c) =>
          ((c['id'] as num?)?.toInt() ?? -1) != id;
      _hoy = _hoy.where(noEs).toList();
      _menos30 = _menos30.where(noEs).toList();
      _sinFecha = _sinFecha.where(noEs).toList();
      _mas30 = _mas30.where(noEs).toList();
      _porVencer = _porVencer.where(noEs).toList();
      _alDia = _alDia.where(noEs).toList();
      if (previo != null) {
        final copia = Map<String, dynamic>.of(previo)
          ..['pagado_hasta'] = _nuevoHastaCobro[id];
        // 1.39 (G1-03): misma clasificación por bandas que la
        // recolocación al cargar (bandaColocacionCobro).
        switch (bandaColocacionCobro(_nuevoHastaCobro[id])) {
          case 'sf':
            _sinFecha = [..._sinFecha, copia];
          case 'p30':
            _mas30 = [..._mas30, copia];
          case 'm30':
            _menos30 = [..._menos30, copia];
          case 'hoy':
            _hoy = [..._hoy, copia];
          case 'pv':
            _porVencer = [..._porVencer, copia];
          default:
            _alDia = [..._alDia, copia];
        }
      }
      if (_saliendoCobroId == id) _saliendoCobroId = null;
      _recalcularVisibles();
    });
    _persistirCobrados();
  }

  /// 1.28 (M4-B1): pulsación larga en una fila = el menú
  /// de acciones de acceso del helper compartido (A5),
  /// sin salir de la lista. Solo dueño (el dominio de
  /// accesos es suyo; el entrenador da el alta desde la
  /// ficha, como siempre).
  Future<void> _menuAccesoLista(Map<String, dynamic> c) async {
    final id = (c['id'] as num?)?.toInt() ?? 0;
    if (id <= 0) return;
    await abrirMenuAccesoDesdeLista(
      context,
      clienteId: id,
      alTerminar: () async {
        _cargar();
        // E3 (C5-02): el menú de acceso también muta datos.
        widget.alCambiarDatos?.call();
      },
      alAbrirFicha: () async {
        await Navigator.of(context).push(RutaIron(
            builder: (_) =>
                FichaScreen(clienteId: id, origenHero: 'listas')));
        _cargar();
        widget.alCambiarDatos?.call();
      },
      alDarAcceso: () async {
        await Navigator.of(context).push(RutaIron(
            builder: (_) => FichaScreen(
                clienteId: id,
                origenHero: 'listas',
                irAAccesoAlAbrir: true)));
        _cargar();
        widget.alCambiarDatos?.call();
      },
    );
  }

  /// 1.36 (136-240): el estado de UNA pasada guiada de
  /// avisos sobre una pestaña entera — la cadena corre
  /// sobre la lista unificada (con fecha + grupo sin
  /// fecha) y al terminar (o al cortarse) deja resumen:
  /// avisados, sin teléfono (nombrados) y pendientes.
  /// 1.36 (136-239): el sin-teléfono se SALTA y se reporta
  /// aquí; nunca se marca «avisado» sin avisar a nadie.
  int _pasadaAvisados = 0;
  int _pasadaTotal = 0;
  // G-A-13 (1.39): el registro es por ID (mapa id → nombre
  // para nombrarlos en el resumen), no por nombre — con la
  // lista de nombres, dos homónimos sin teléfono contaban
  // UNO y el resumen inventaba un «sin avisar» fantasma.
  final Map<int, String> _pasadaSinTelefono = {};

  /// Índice del próximo sin avisar CON teléfono desde
  /// [desde] en la cadena unificada; los sin-teléfono del
  /// camino se registran en la pasada (136-239) y se
  /// saltan. -1 si no queda nadie avisables.
  int _siguienteAvisable(List<Map<String, dynamic>> cadena, int desde) {
    for (var j = desde; j < cadena.length; j++) {
      final c = cadena[j];
      final id = (c['id'] as num?)?.toInt() ?? 0;
      if (_avisados.contains(id)) continue;
      // 1.39 (G1-09): la pasada salta a la Casa y a los
      // pausados — no son avisables.
      if (esCuentaCasa(c) || _pausados.contains(id)) continue;
      if (_movilCliente(c) == null) {
        _pasadaSinTelefono.putIfAbsent(
            id, () => '${c['nombre'] ?? 'Cliente'}');
        continue;
      }
      return j;
    }
    return -1;
  }

  void _resumenPasada({bool cortada = false}) {
    final pendientes =
        _pasadaTotal - _pasadaAvisados - _pasadaSinTelefono.length;
    final partes = <String>[
      '$_pasadaAvisados avisado${_pasadaAvisados == 1 ? '' : 's'}',
      if (_pasadaSinTelefono.isNotEmpty)
        '${_pasadaSinTelefono.length} sin teléfono',
      if (pendientes > 0) '$pendientes sin avisar',
    ];
    // F2G-15 (122-19): una pasada CORTADA no se pinta como
    // éxito, y el aviso dura lo que su texto tarda en leerse.
    final textoResumen =
        '${cortada ? 'Pasada cortada' : 'Pasada terminada'}: '
        '${partes.join(' · ')}';
    // 20×20 T3 · S02-84: los NOMBRES de los sin-teléfono
    // ya no se interpolan en el aviso transitorio — son
    // lo que exige actuar (pedirles el número o avisarles
    // en persona) y van en un diálogo que queda hasta
    // cerrarlo, uno por línea. El aviso lleva solo conteos.
    if (_pasadaSinTelefono.isNotEmpty && mounted) {
      DialogoApp.confirmar(
        context,
        titulo: cortada ? 'Pasada cortada' : 'Pasada terminada',
        mensaje: '$textoResumen\n\n'
            'Sin teléfono (no se les pudo avisar):\n'
            '${_pasadaSinTelefono.values.map((n) => '• $n').join('\n')}',
        aceptar: 'Entendido',
        cancelar: '',
        icono: Icons.phone_missed_rounded,
      );
      return;
    }
    mostrarSnack(
      context,
      textoResumen,
      significado:
          cortada ? SignificadoChip.alerta : SignificadoChip.exito,
      duracion:
          Duration(seconds: (textoResumen.length / 12).ceil().clamp(4, 15)),
    );
  }

  /// 1.28 (M4-B5): «Avisar a los atrasados de esta
  /// pestaña» — arranca la pasada GUIADA sobre la lista
  /// visible: cada aviso sigue siendo toque a toque por
  /// persona (WhatsApp se abre con la plantilla aprobada
  /// y la línea automática de la casa, vía _avisarEnCadena)
  /// y cada marcado queda registrado como siempre.
  /// 1.36 (136-240): la cadena es ÚNICA sobre la pestaña
  /// entera (la lista principal y el grupo sin fecha son
  /// una sola cola) y deja resumen final (ver _resumenPasada).
  void _avisarPestana(
      List<Map<String, dynamic>> rows,
      List<Map<String, dynamic>>? cola) {
    final cadena = [...rows, ...?cola];
    _pasadaAvisados = 0;
    _pasadaSinTelefono.clear();
    // A10-21·f: el total de la pasada cuenta SOLO avisables
    // (la regla de _siguienteAvisable): fuera la Casa y los
    // pausados, que antes engordaban el «sin avisar» del
    // resumen sin poder ser avisados jamás.
    // 1.50 (B4a-15): el total sale del conteo ÚNICO de
    // avisables (también fuera los sin teléfono, que
    // A10-21·f aún contaba y el resumen restaba a mano).
    _pasadaTotal = conteoAvisablesPasada(cadena,
        avisados: _avisados, pausados: _pausados);
    final i = _siguienteAvisable(cadena, 0);
    if (i < 0) {
      _resumenPasada();
      return;
    }
    _avisarEnCadena(cadena, i, enPasada: true);
  }

  /// 1.36 (136-259): el fundido de la casa entre el vacío
  /// y la lista de una pestaña al buscar (el corte seco
  /// esqueleto→contenido va en el CruceEstados del cuerpo).
  /// 1.50 (B4a-06): la acción del vacío de la pestaña
  /// [pestana]: «Ver «X»» hacia la primera pestaña con
  /// filas (en círculo); sin destino, no hay acción.
  String? _textoAccionVacioPara(int pestana) {
    final d = pestanaDestinoVacioListas(_conteosPestanas, pestana);
    return d < 0 ? null : 'Ver «${VistaLista.nombresPestana[d]}»';
  }

  VoidCallback? _accionVacioPara(int pestana) {
    final d = pestanaDestinoVacioListas(_conteosPestanas, pestana);
    return d < 0 ? null : () => _tab.animateTo(d);
  }

  List<int> get _conteosPestanas => [
        _visHoy.length,
        _visPorVencer.length,
        _visMenos30.length + _visSinFecha.length,
        _visMas30.length,
        _visAlDia.length,
      ];

  Widget _conCruce(Widget w, bool vacio) =>
      CruceEstados(estado: vacio ? 'vacio' : 'contenido', child: w);

  /// 1.32: la barra de pestañas de vencimientos, compartida
  /// entre el AppBar (pantalla suelta) y el cuerpo (embebida
  /// en el Pilar 2).
  // 1.36 (136-250): el rótulo de una pestaña SIN la cifra
  // en cero — la pestaña existe (es navegación); la cifra
  // sobra cuando vale 0 (regla del cero de Jc, la misma
  // que la insignia del pilar cumple con su `> 0`).
  String _rotuloPestana(String nombre, int n) =>
      n > 0 ? '$nombre ($n)' : nombre;

  TabBar _barraPestanas() => TabBar(
          controller: _tab,
          // 1.36 (136-307/317): las pestañas no heredan la
          // ranura del framework: etiqueta fijada a la
          // escala de la casa.
          labelStyle: AppTexto.subtitulo,
          unselectedLabelStyle: AppTexto.secundario,
          isScrollable: true,
          tabs: [
            // L1 (estéticas 1.19): cada pestaña lleva su color
            // semántico — ámbar para Hoy/Por vencer, rojo para
            // los dos Atrasados, verde para Al día — para ver la
            // urgencia sin leer el número.
            // 1.28 (M4-C1): las cifras de las pestañas
            // CUENTAN hasta su número al cargar (y se
            // mueven al cambiar), en vez de saltar de (0)
            // al total.
            Tab(
              child: _NumeroAnimado(
                valor: _visHoy.length.toDouble(),
                builder: (_, v) => Text(
                    _rotuloPestana('Hoy', v.round()),
                    style: TextStyle(
                        color: AppColores.alertaTexto(context),
                        fontWeight: FontWeight.w600)),
              ),
            ),
            Tab(
              // 1.25 T116 (F1-22): la pestaña dice su
              // ventana — el semáforo del avatar se pone
              // ámbar a los 7 días y sin el rótulo parecía
              // que faltaban clientes de 4-7 días.
              child: _NumeroAnimado(
                valor: _visPorVencer.length.toDouble(),
                builder: (_, v) => Text(
                    _rotuloPestana('Por vencer · 3 días', v.round()),
                    style: TextStyle(
                        color: AppColores.alertaTexto(context),
                        fontWeight: FontWeight.w600)),
              ),
            ),
            Tab(
              child: _NumeroAnimado(
                valor: (_visMenos30.length + _visSinFecha.length)
                    .toDouble(),
                builder: (_, v) => Text(
                    _rotuloPestana(
                        'Atrasados -30d y sin fecha', v.round()),
                    style: TextStyle(
                        color: AppColores.errorTexto(context),
                        fontWeight: FontWeight.w600)),
              ),
            ),
            Tab(
              child: _NumeroAnimado(
                valor: _visMas30.length.toDouble(),
                builder: (_, v) => Text(
                    _rotuloPestana('Atrasados +30d', v.round()),
                    style: TextStyle(
                        color: AppColores.errorTexto(context),
                        fontWeight: FontWeight.w600)),
              ),
            ),
            Tab(
              child: _NumeroAnimado(
                valor: _visAlDia.length.toDouble(),
                builder: (_, v) => Text(
                    _rotuloPestana('Al día', v.round()),
                    style: TextStyle(
                        color: AppColores.exitoTexto(context),
                        fontWeight: FontWeight.w600)),
              ),
            ), // v1.2.1
          ],
        );

  /// 1.36 (136-242): la barra de sub-pestañas con la pista
  /// de desborde de la casa — al abrir con una pestaña
  /// distinta de la primera, la seleccionada nacía cortada
  /// sin señal de que hubiera más a los lados.
  /// 1.41 (pieza 4): la pista ya NO envuelve la barra en su
  /// propio SingleChildScrollView (ScrollPropioConPista):
  /// la TabBar trae su scroll interno y los dos scrolls
  /// anidados se peleaban el gesto — la franja rebotaba al
  /// inicio al soltar el dedo y no dejaba ver las pestañas
  /// siguientes. Ahora se desplaza SOLO el scroll de la
  /// barra y se queda donde el dedo lo deja.
  Widget _barraPestanasConPista() => SizedBox(
        height: 48,
        child: ScrollPropioConPista(
          colorFondo: Theme.of(context).scaffoldBackgroundColor,
          child: _barraPestanas(),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
            appBar: widget.embebida
          ? null
          : appBarIron( 'Vencimientos',
              bottom: PreferredSize(
                  preferredSize: const Size.fromHeight(48),
                  child: _barraPestanasConPista())),
      body: Column(
        children: [
          // 1.30 (Oleada D6, UI130-20): banner compacto,
          // como en Buscar, y la fila «Ordenar:» se funde
          // en la fila del buscador como menú de orden
          // (los mismos 3 órdenes y la misma semántica
          // F1-24: la elección manual manda).
          // 1.35 (campo nº 13): embebida, la banda no se
          // pinta — el estado de sync lo dice una sola vez
          // la píldora de la cabecera de la app. La banda
          // queda FUERA de la pila plegable: es de CAMPO-13,
          // no de esta pila.
          if (!widget.embebida) const SyncBanner(compact: true),
          // 1.50 (B4a-05): franja persistente de pausas
          // sin verificar, con reintento de la carga.
          if (_pausasSinVerificar)
            FranjaPausasSinVerificar(onReintentar: _cargar),
          // 1.35 (CAMPO-3): la pila propia de la pantalla
          // (sub-pestañas si va embebida + buscador con su
          // menú de orden + fila de vistas) se recoge al
          // bajar y vuelve al subir, con el AnimatedSize
          // del patrón de Suplementos. Ningún bloque se
          // elimina: todo vuelve a estar a un gesto.
          // 1.50 (B4a-02, MATIZADA): pestañas y buscador
          // salen del pliegue — son navegación y entrada, no
          // se esconden al bajar; el pliegue (AnimatedSize)
          // recoge SOLO la fila de vistas guardadas. La
          // línea resumen F2G-14 se conserva: ocupa el sitio
          // de la fila de vistas cuando la pila se pliega.
          if (widget.embebida) _barraPestanasConPista(),
                      // 16/25: buscador (nombre o teléfono, en las 5 pestañas).
                      Padding(
            padding:
                const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: CampoTexto(
                    controller: _busquedaCtrl,
                    // 1.36 (136-261): el hint dice el
                    // alcance real del buscador — también
                    // encuentra por teléfono (dígitos del
                    // teléfono efectivo, prefijo 53
                    // normalizado), no solo por nombre.
                    hint: 'Buscar cliente, teléfono o carnet…',
                    icono: Icons.search_rounded,
                    onChanged: (v) =>
                        setState(() {
                          _busqueda = v.trim();
                          _recalcularVisibles();
                        }),
                  ),
                ),
                // F2G-16 (122-20): el hueco del botón se reserva
                // SIEMPRE — el campo no se estrecha bajo el dedo
                // al teclear el primer carácter.
                SizedBox(
                  width: 48,
                  child: _busqueda.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded),
                          tooltip: 'Limpiar búsqueda',
                          onPressed: () {
                            _busquedaCtrl.clear();
                            setState(() {
                              _busqueda = '';
                              _recalcularVisibles();
                            });
                          },
                        )
                      : null,
                ),
                PopupMenuButton<String>(
                  popUpAnimationStyle: estiloAparicionMenuDe(context),
                  tooltip: 'Ordenar la lista',
                  // 1.50 (B4a-10): el orden vigente se lee
                  // junto al icono, sin abrir el menú.
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.sort_rounded),
                      const SizedBox(width: 4),
                      Text(etiquetaOrdenListas(_orden),
                          style: AppTexto.secundario),
                    ],
                  ),
                  onSelected: (v) => setState(() {
                    // F1-24: la elección manual manda
                    // sobre el defecto por pestaña.
                    // 1.36 (136-246): manda SOLO en esta
                    // pestaña, y «defecto» la restaura.
                    if (v == 'defecto') {
                      _ordenManualPorPestana.remove(_tab.index);
                      _orden = _defectoOrden(_tab.index);
                    } else {
                      _ordenManualPorPestana[_tab.index] = v;
                      _orden = v;
                    }
                    _recalcularVisibles();
                  }),
                  itemBuilder: (ctx) => [
                    CheckedPopupMenuItem(
                        value: 'nombre',
                        checked: _orden == 'nombre',
                        child: const Text('Nombre')),
                    CheckedPopupMenuItem(
                        value: 'vencimiento',
                        checked: _orden == 'vencimiento',
                        child: const Text('Vencimiento')),
                    CheckedPopupMenuItem(
                        value: 'dias',
                        checked: _orden == 'dias',
                        child: const Text('Días restantes')),
                    // 1.36 (136-246): el gesto de
                    // restauración del orden por defecto
                    // de la pestaña, visible en el menú.
                    const PopupMenuDivider(),
                    PopupMenuItem(
                        value: 'defecto',
                        child: Text(
                            'Volver al orden de esta pestaña')),
                  ],
                ),
              ],
            ),
                      ),
          AnimatedSize(
            duration: AppMovimiento.media,
            curve: AppMovimiento.curvaSuave,
            alignment: Alignment.topCenter,
            child: _pilaVisible
                ? _filaVistas()
                : Padding(
                    padding:
                        const EdgeInsets.fromLTRB(16, 4, 16, 0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '${VistaLista.nombresPestana[_tab.index]}'
                        '${_busqueda.isNotEmpty ? ' · «$_busqueda»' : ''}'
                        ' · orden: ${switch (_orden) { 'vencimiento' => 'por vencimiento', 'dias' => 'por días restantes', _ => 'por nombre' }}',
                        style: AppTexto.minuscula.copyWith(
                            color:
                                AppColores.textoSecundario(context)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
          ),
          // A10-17·f: indicador de recarga — la lista
          // anterior sigue visible debajo.
          if (_recargando)
            const LinearProgressIndicator(
              minHeight: 2,
              color: AppColores.naranja,
              backgroundColor: Colors.transparent,
            ),
          Expanded(
            // 1.28 (M4-A2/R1M4-M2): mientras la primera foto
            // carga, esqueleto honesto en vez de las pestañas
            // vacías afirmando «Todo al día».
            // 1.36 (136-259): el paso esqueleto→contenido va
            // con el fundido de la casa (CruceEstados), no
            // con corte seco.
            child: CruceEstados(
              estado: _cargando ? 'cargando' : 'contenido',
              child: _cargando
                // 1.28 (M4-C1): el esqueleto tiene la FORMA
                // de las filas reales de esta pantalla
                // (avatar, dos líneas, dos botones redondos),
                // no tarjetas genéricas.
                ? const SkeletonFilasListas(items: 6)
                : TabBarView(
              controller: _tab,
              children: [
                // 1.50 (B4a-06): destinos de los vacíos —
                // primera pestaña con filas en círculo.
                // (Se calculan como variables del build vía
                // el helper puro pestanaDestinoVacioListas;
                // cada _lista recibe el suyo ya resuelto.)
                // 1.36 (136-249): el vacío de «Hoy» se
                // acota a su pestaña — «Todo al día.» era
                // una afirmación global falsa con decenas
                // de atrasados detrás.
                _conCruce(
                    _lista(_visHoy, Icons.celebration_rounded,
                        pestana: 0,
                        'Nadie vence hoy', 'Ningún cliente vence hoy.',
                        esColaCobro: true,
                        estimado: _estimadoHoy,
                        avisadosPre: _avisHoy,
                        textoAccionVacio: _textoAccionVacioPara(0),
                        onAccionVacio: _accionVacioPara(0),
                        ilustracionVacio: 'assets/vacio_reloj.webp'),
                    _visHoy.isEmpty),
                // 1.25 T116 (F1-25): fuera la celebración
                // en pestañas de deuda y en «Por vencer»:
                // icono tranquilo y, en atrasados, el paso
                // siguiente (ir a «Al día»).
                _conCruce(
                    _lista(_visPorVencer,
                        pestana: 1,
                        Icons.check_circle_rounded, 'Nadie por vencer',
                        'Nada en los próximos 3 días.',
                        esColaCobro: true,
                        estimado: _estimadoPorVencer,
                        avisadosPre: _avisPorVencer,
                        textoAccionVacio: _textoAccionVacioPara(1),
                        onAccionVacio: _accionVacioPara(1)),
                    _visPorVencer.isEmpty),
                _conCruce(
                    _lista(_visMenos30,
                        pestana: 2,
                        Icons.check_circle_rounded,
                        'Sin atrasados de menos de un mes',
                        'Nada de menos de un mes.',
                        esColaCobro: true,
                        estimado: _estimadoMenos30,
                        cola: _visSinFecha,
                        avisadosPre: _avisMenos30,
                        tituloCola: 'Sin fecha de vencimiento',
                        textoAccionVacio: _textoAccionVacioPara(2),
                        onAccionVacio: _accionVacioPara(2)),
                    _visMenos30.isEmpty && _visSinFecha.isEmpty),
                _conCruce(
                    _lista(_visMas30,
                        pestana: 3,
                        Icons.check_circle_rounded,
                        'Sin atrasados de más de un mes',
                        'Nada de más de un mes.',
                        esColaCobro: true,
                        estimado: _estimadoMas30,
                        avisadosPre: _avisMas30,
                        textoAccionVacio: _textoAccionVacioPara(3),
                        onAccionVacio: _accionVacioPara(3)),
                    _visMas30.isEmpty),
                _conCruce(
                    _lista(_visAlDia,
                        pestana: 4, // v1.2.1
                        Icons.check_circle_rounded, 'Nadie al día',
                        'Ningún cliente de esta lista está al día.',
                        avisadosPre: _avisAlDia,
                        textoAccionVacio: _textoAccionVacioPara(4),
                        onAccionVacio: _accionVacioPara(4)),
                    _visAlDia.isEmpty),
              ],
            ),
            ),
          ),
        ],
      ),
    );
  }

  /// v1.2.4 (C7): móvil cubano del cliente para wa.me (con prefijo
  /// 53) o null. Argón P3#5: normalizarTelefonoWaMe acepta 5 y 6.
  /// 1.29 (Oleada 3, FB-01): es el teléfono EFECTIVO (movil
  /// primero) — el de `telefono` a pelo dejaba sin aviso al
  /// migrado cuyo número vive en `movil`.
  String? _movilCliente(Map<String, dynamic> c) {
    final normalizado = telefonoEfectivoWa(c);
    return normalizado.isEmpty ? null : normalizado;
  }

  Future<String?> _elegirAviso(Map<String, dynamic> c) async {
    // 1.36 (136-239): sin teléfono NO se devuelve 'marcar'
    // — marcar sin avisar a nadie dejaba al cliente verde
    // «avisado» sin contacto alguno. La vía es 'sinTelefono':
    // quien llama lo salta, lo dice y lo reporta aparte.
    if (_movilCliente(c) == null) return 'sinTelefono';
    // SL-3 (G02-3, familia UI-12): la elección del aviso de
    // WhatsApp se presenta con la hoja de la casa
    // (showHojaIron), como el resto de la app — antes era un
    // showModalBottomSheet crudo con SafeArea propio. El
    // contrato no cambia: 'whatsapp' | 'marcar' | null.
    // (Las otras dos presentaciones del aviso viven en
    // buscar.dart, fuera del mapa de este carril.)
    return showHojaIron<String>(
      context,
      titulo: 'Avisar a ${c['nombre'] ?? 'este cliente'}',
      icono: Icons.chat_rounded,
      cuerpo: Builder(
        builder: (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.chat_rounded, color: AppColores.exito),
              title: const Text('Avisar por WhatsApp'),
              subtitle: const Text('Abre WhatsApp con el mensaje escrito'),
              onTap: () => Navigator.pop(ctx, 'whatsapp'),
            ),
            ListTile(
              leading: const Icon(Icons.check_circle_outline_rounded),
              title: const Text('Solo marcar como avisado'),
              onTap: () => Navigator.pop(ctx, 'marcar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<bool> _abrirWhatsapp(Map<String, dynamic> c) async {
    // 1.39 (G1-09): ni la Casa ni un pausado reciben aviso de
    // vencimiento por WhatsApp, venga la llamada de donde venga.
    if (esCuentaCasa(c) ||
        _pausados.contains((c['id'] as num?)?.toInt())) {
      return false;
    }
    final movil = _movilCliente(c);
    if (movil == null) return false;
    // 1.36 (136-251): la plantilla es la ÚNICA de la casa
    // (mensajeWaSegunEstado de negocio.dart, la misma de
    // Bandeja y Buscar) — Listas ya no compone la suya, y
    // el sin-fecha recibe su texto propio de «nunca pagó»
    // en vez del falso «está por vencer».
    final msg = mensajeWaSegunEstado(c);
    // A10-19·f: launchUrl puede LANZAR (sin app que abra el
    // enlace): la excepción no escapa — es un «no se pudo».
    bool ok;
    try {
      ok = await launchUrl(
          Uri.parse('https://wa.me/$movil?text=${Uri.encodeComponent(msg)}'),
          mode: LaunchMode.externalApplication);
    } catch (e) {
      AppLog.error('listas', 'abrir_whatsapp_fallo', d: '$e');
      ok = false;
    }
    if (!ok && mounted) {
      mostrarSnack(context, 'No se pudo abrir WhatsApp', significado: SignificadoChip.error);
    }
    return ok;
  }

  /// Yunque 3 (K5-4): espejo del patrón de Cumpleaños
  /// (1.26, MEDIA 4): abrir WhatsApp NO prueba que el mensaje
  /// se envió (launchUrl solo confirma que la app abrió con
  /// el texto listo). La marca «avisado» — que aquí dura todo
  /// el ciclo del vencimiento — solo se pone si el usuario
  /// confirma el envío al volver. Sin confirmación, el
  /// cliente sigue sin avisar y la pasada guiada lo vuelve a
  /// ofrecer. La vía «Solo marcar como avisado» de
  /// _elegirAviso sigue marcando directo: es el gesto expreso.
  Future<bool> _confirmarEnvioWhatsApp(String nombre) async {
    if (!mounted) return false;
    final r = await showDialog<bool>(
      context: context,
      // 1.35 (UI-12, oleada 1): con el diálogo de la casa;
      // los botones conservan su peso (el «Sí, enviado»
      // sigue siendo el principal).
      builder: (ctx) => DialogoApp(
        titulo: '¿Se envió el aviso?',
        contenido: Text('WhatsApp se abrió con el mensaje listo '
            'para $nombre. Solo se marca «Avisado» si '
            'confirmas que lo enviaste.'),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('No lo envié')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Sí, enviado')),
        ],
      ),
    );
    return r == true;
  }

  /// F10 (1.20): avisar a un cliente de la lista y, si
  /// quedan más sin avisar DESPUÉS de él, ofrecer en el
  /// propio aviso el paso directo al siguiente (sin volver
  /// a buscarlo en la lista). La cadena sigue mientras el
  /// usuario la acepte; solo aplica al aviso por WhatsApp.
  Future<void> _avisarEnCadena(
      List<Map<String, dynamic>> rows, int idx,
      {bool enPasada = false}) async {
    final c = rows[idx];
    final id = (c['id'] as num?)?.toInt() ?? 0;
    // 1.39 (G1-09): la cadena de avisos tampoco toca a la Casa
    // ni a un pausado (defensa en profundidad tras quitar la
    // campana de sus filas de «Al día»).
    if (esCuentaCasa(c) || _pausados.contains(id)) return;
    // v1.2.4 (C7): avisar por WhatsApp con el mensaje ya
    // escrito si tiene teléfono.
    final via = await _elegirAviso(c);
    if (!mounted) return;
    // 1.36 (136-239): sin teléfono no se marca nada — se
    // dice en el acto y, en pasada, se reporta en el
    // resumen y la cadena sigue con el siguiente avisable.
    if (via == 'sinTelefono') {
      mostrarSnack(context,
          '${c['nombre']} no tiene teléfono: no se marcó como avisado',
          significado: SignificadoChip.alerta);
      if (enPasada) {
        _pasadaSinTelefono.putIfAbsent(
            id, () => '${c['nombre'] ?? 'Cliente'}');
        final i = _siguienteAvisable(rows, idx + 1);
        if (i >= 0) {
          _avisarEnCadena(rows, i, enPasada: true);
        } else {
          _resumenPasada();
        }
      }
      return;
    }
    if (via == null) {
      // Hoja cerrada sin elegir: en pasada, el corte se
      // declara con su resumen (136-240), no en silencio.
      if (enPasada) _resumenPasada(cortada: true);
      return;
    }
    if (via == 'whatsapp') {
      final ok = await _abrirWhatsapp(c);
      if (!ok) {
        if (enPasada && mounted) _resumenPasada(cortada: true);
        return;
      }
      // K5-4: sin confirmación de envío no hay marca ni
      // cadena: el cliente no sale de la pasada de avisos.
      // F2G-15 (122-13): nombre COMPLETO, como lo desambigua
      // la fila — nada de reducirlo al primer nombre al confirmar.
      final nombre = '${c['nombre'] ?? ''}'.trim();
      if (!await _confirmarEnvioWhatsApp(nombre)) {
        if (enPasada && mounted) _resumenPasada(cortada: true);
        return;
      }
    }
    // A10-19·f: la marca va capturada — si falla, se dice y
    // la pasada se corta con su resumen; no se sigue como
    // si el cliente hubiera quedado avisado.
    try {
      await LocalDb.instance
          .marcarAvisado(id, pagadoHasta: c['pagado_hasta'] as String?);
    } catch (e) {
      AppLog.error('listas', 'marcar_avisado_fallo', d: '$e');
      if (!mounted) return;
      mostrarSnack(context,
          'No se pudo marcar como avisado a ${c['nombre']}',
          significado: SignificadoChip.error);
      if (enPasada) _resumenPasada(cortada: true);
      return;
    }
    if (!mounted) return;
    // D-08: el conjunto en memoria refleja la marca al momento
    // (la búsqueda del siguiente no relee la BD por candidato).
    // F1-26: también la fecha, para que el chip salga ya.
    setState(() {
      _avisados.add(id);
      _avisadoEl[id] = ahoraHabana();
      _refrescarConteosAvisados();
    });
    // E3 (C5-02): la marca es local y la sync no tiene por
    // qué enterarse: el contenedor recuenta su insignia ya.
    widget.alCambiarDatos?.call();
    if (enPasada) _pasadaAvisados++;
    // 1.36 (136-240): el siguiente se busca en la cadena
    // ENTERA y también tras un «Solo marcar» (antes esa
    // vía cortaba la pasada en silencio); los sin-teléfono
    // del camino se saltan y se reportan (136-239).
    final idxSiguiente = _siguienteAvisable(rows, idx + 1);
    if (!mounted) return;
    if (idxSiguiente >= 0) {
      final nombreSig =
          '${rows[idxSiguiente]['nombre'] ?? ''}'.split(' ').first;
      mostrarSnack(
        context,
        '${c['nombre']} marcado como avisado',
        significado: SignificadoChip.exito,
        accion: 'Siguiente: $nombreSig',
        alAccion: () =>
            _avisarEnCadena(rows, idxSiguiente, enPasada: enPasada),
      );
    } else if (enPasada) {
      _resumenPasada();
    } else {
      mostrarSnack(
          context, '${c['nombre']} marcado como avisado',
          significado: SignificadoChip.exito);
    }
    setState(() {});
  }

  Widget _lista(List<Map<String, dynamic>> rows, IconData iconoVacio,
      String tituloVacio, String subtituloVacio,
      {// 1.36 H-C1 (136-584): índice de ESTA pestaña —
      // el vacío solo despliega la pila si es la visible.
      required int pestana,
      // 1.25 T46: cabecera de cola de cobro (atrasados).
      bool esColaCobro = false,
      // 1.30 (Oleada D6, UI130-22): ilustración del
      // vacío de ESTA pestaña (solo «Hoy» la trae).
      String? ilustracionVacio,
      double estimado = 0,
      List<Map<String, dynamic>>? cola,
      // 1.34 Campo 2 (P-5): conteo de avisados memoizado
      // por la pantalla (ver _refrescarConteosAvisados);
      // sin él se cae al escaneo de siempre.
      required int avisadosPre,
      String? tituloCola,
      // 1.25 T116 (F1-25): acción del vacío (p. ej. ir a
      // «Al día» desde un «Sin atrasados»).
      String? textoAccionVacio,
      VoidCallback? onAccionVacio}) {
    // 1.25 T09: grupo final separado (los sin fecha en
    // «Atrasados -30d»): cabecera propia y posición fija
    // tras la lista principal, con sus mismas filas.
    final hayCola = cola != null && cola.isNotEmpty;
    if (rows.isEmpty && !hayCola) {
      // 1.36 H-C1 (136-584): con el vacío pintado, la pila
      // (búsqueda/orden/pestañas) vuelve a desplegarse: es
      // el control que permite salir del vacío y no puede
      // quedar plegado detrás del scroll.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_pilaVisible && _tab.index == pestana) {
          setState(() => _pilaVisible = true);
        }
      });
      // 1.25 Panel 14: la causa manda — si la carga falló,
      // el vacío lo dice y ofrece reintentar (antes que la
      // búsqueda y que el «nadie vence» de la pestaña).
      if (_falloCarga) {
        return EstadoVacio(
          icono: Icons.cloud_off_rounded,
          titulo: 'No se pudo cargar esta lista',
          subtitulo: 'Los datos de este teléfono no '
              'respondieron; lo de las demás pestañas '
              'también puede estar incompleto.',
          textoAccion: 'Reintentar',
          onAccion: _cargar,
        );
      }
      // 16/25: con búsqueda activa, el vacío es por la búsqueda
      // (no porque nadie venza) y ofrece limpiarla.
      if (_busqueda.isNotEmpty) {
        return EstadoVacio(
          icono: Icons.search_off_rounded,
          titulo: 'Sin coincidencias',
          subtitulo: 'Ningún cliente de esta lista coincide '
              'con «$_busqueda».'
              '${textoConteoCruzadoListas(pestanaActual: pestana, conteosPorPestana: [
                _visHoy.length,
                _visPorVencer.length,
                _visMenos30.length + _visSinFecha.length,
                _visMas30.length,
                _visAlDia.length,
              ])}',
          textoAccion: 'Limpiar búsqueda',
          onAccion: () {
            _busquedaCtrl.clear();
            setState(() {
              _busqueda = '';
              _recalcularVisibles();
            });
          },
        );
      }
      return EstadoVacio(
          ilustracion: ilustracionVacio,
          icono: iconoVacio,
          titulo: tituloVacio,
          subtitulo: subtituloVacio,
          textoAccion: textoAccionVacio,
          onAccion: onAccionVacio);
    }
    // 1.25 T46: la cabecera cuenta como primer ítem y
    // desplaza los índices de filas y de la cola.
    // 1.36 (136-235): la cabecera existe sobre el conjunto
    // ENTERO de la pestaña (con fecha + sin fecha): si
    // todos son sin-fecha también hay cabecera, y su «N
    // clientes» es el mismo total que la pestaña promete.
    // 1.25 T50: progreso de la sesión de avisos sobre ESTA
    // lista — «N de M avisados» con su barra. Solo aparece
    // cuando ya hay alguien avisado (la sesión empezó);
    // sin avisos, la lista queda como siempre.
    final totalLista = rows.length + (cola?.length ?? 0);
    final desplaza = esColaCobro && totalLista > 0 ? 1 : 0;
    // P-5/A10-09·f: el conteo llega SIEMPRE memoizado de
    // los 5 llamadores de build; el escaneo de respaldo
    // (con su cast divergente) era rama muerta.
    final avisadosLista = avisadosPre;
    // 1.34 Campo 2 (P-7): el gesto sigue la regla de Jc
    // vía refrescoGeneralIron — fresco (≤10 min) solo
    // relee lo local; viejo corre un ciclo completo
    // antes de releer. Sin avisos, como siempre aquí.
    final lista = RefrescoIron(
      onRefresh: () => refrescoGeneralIron(releer: _cargar),
      // 1.35 (CAMPO-3): el oído del pliegue de la pila,
      // DENTRO del RefrescoIron (el RefreshIndicator se
      // queda las notificaciones que procesa; fuera no
      // llegarían) — el patrón de Suplementos.
      child: NotificationListener<UserScrollNotification>(
        onNotification: _alDesplazarLista,
        child: ListView.separated(
        itemCount: (_falloCarga ? 1 : 0) +
            desplaza +
            rows.length +
            (hayCola ? cola.length + 1 : 0),
        separatorBuilder: (_, i) => Divider(
            height: 1,
            // F2G-16 (122-10): la sangría de fila de cliente no
            // se aplica cuando lo siguiente es una cabecera de
            // texto completo (cola o aviso de datos viejos).
            indent: (hayCola &&
                    i + 1 ==
                        (_falloCarga ? 1 : 0) + desplaza + rows.length)
                ? 0
                : 84,
            color: AppColores.borde(context)),
        itemBuilder: (ctx, i) {
          // 1.36 H-C1 (136-585): con filas en memoria, una
          // recarga fallida se AVISA arriba (datos
          // desactualizados + Reintentar), no se calla.
          if (_falloCarga && i == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Row(
                children: [
                  const Icon(Icons.cloud_off_rounded,
                      size: 18, color: AppColores.alerta),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                        'Datos desactualizados: la última '
                        'recarga falló.',
                        style: AppTexto.secundario),
                  ),
                  TextButton(
                    onPressed: _cargar,
                    child: const Text('Reintentar'),
                  ),
                ],
              ),
            );
          }
          if (_falloCarga) i -= 1;
          if (desplaza == 1 && i == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              // 1.28 (M4-C6): al cobrar, la cabecera
              // DESCUENTA la cantidad con una cuenta
              // animada hasta el nuevo estimado.
              child: _NumeroAnimado(
                valor: estimado,
                // 1.36 (136-235): el «N clientes» es el
                // total de la pestaña (con fecha + sin
                // fecha), el mismo conjunto que el estimado
                // suma y que la pestaña promete.
                // 1.36 (136-236): la convención se declara
                // ENTERA: mensualidad en efectivo, salvo
                // tarifa especial vigente (que manda la suya).
                // 1.36 (136-254): en el teléfono del
                // entrenador la declaración dice además que
                // su estimado no ve las especiales del dueño
                // (espejo prohibido para su rol): la
                // diferencia queda declarada en la superficie.
                builder: (_, v) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '≈ ${fmtMontoConMoneda(v, 'CUP')} por cobrar · '
                      '$totalLista cliente${totalLista == 1 ? '' : 's'}',
                      style: AppTexto.subtitulo
                          .copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      'Una mensualidad en efectivo de cada uno; '
                      'con tarifa especial, la suya'
                      '${AuthService().isOwner ? '.' : '; en este '
                          'teléfono, sin las tarifas especiales '
                          'del dueño.'}',
                      style: AppTexto.minuscula.copyWith(
                          color: AppColores.textoSecundario(context)),
                    ),
                  ],
                ),
              ),
            );
          }
          i -= desplaza;
          if (hayCola && i == rows.length) {
            return Padding(
              padding:
                  const EdgeInsets.fromLTRB(16, 20, 16, 4),
              child: Text(
                  '${tituloCola ?? 'Sin fecha'} (${cola.length})',
                  style: AppTexto.secundario.copyWith(
                      fontWeight: FontWeight.bold)),
            );
          }
          final enCola = hayCola && i > rows.length;
          final c = enCola ? cola[i - rows.length - 1] : rows[i];
          final listaCadena = enCola ? cola : rows;
          final iCadena = enCola ? i - rows.length - 1 : i;
          final id = (c['id'] as int?) ?? 0;
          // 1.39 (G1-09, nº77 del consolidado): en «Al día»,
          // la fila de la Casa (nunca paga mensualidad) y la
          // del pausado (su vencimiento no corre) NO llevan
          // campana de aviso ni cobro rápido: avisar de
          // vencida a un congelado y cobrar a la Casa son
          // acciones imposibles.
          final sinAccionesVencimiento = pestana == 4 &&
              (esCuentaCasa(c) || _pausados.contains(id));
          // L2 (estéticas 1.19): la fila avisada lleva acento
          // verde en el borde izquierdo.
          // D-08 (1.21): avisado sale del conjunto precargado,
          // no de un FutureBuilder por fila y reconstrucción.
          final avisado = _avisados.contains(id);
          // 1.22 Diseño Bloque 1 (T3): cascada acotada —
          // FadeEntrada solo anima los primeros 10 ítems y
          // dentro de la ventana de 400 ms del montaje.
          // 1.34 Campo 2 (P-8): cada fila es su propia capa
          // de raster — al desplazar, el compositor traslada
          // la fila sin repintarla (su botón de cobro lleva
          // la sombra blur 12 de la casa; repintarla por
          // frame era parte de los tirones de la lista). La
          // sombra NO se abarata: es el valor de diseño del
          // botón primario (D-18) y no se degrada por lista.
          final filaPintada = RepaintBoundary(
            child: FadeEntrada(
            indice: i,
            child: Container(
                // F2G-15 (122-12): «avisado» se dice con UNA
                // señal — el chip con su fecha; fuera el borde
                // verde redundante.
                child: FilaCliente(
            cliente: c,
            // 1.36 (136-245): Listas desambigua homónimos
            // como Buscar — la línea «📞 teléfono / Carnet
            // ··xxxx» distingue a dos clientes del mismo
            // nombre sin entrar en la ficha.
            // 1.50 (B4a-12): solo con homónimo REAL en la
            // lista visible (antes: siempre, con la línea
            // de contacto en todas las filas).
            desambiguar: hayHomonimoEnLista(listaCadena, c),
            // 1.36 (136-241): la fila del pausado dice su
            // pausa (chip y anillo), no su vencimiento.
            enPausa: _pausados.contains(id),
            // 20×20 (S02-122, grupo «ventana-por-vencer»,
            // decisión recogida del formulario de Jc del
            // 2026-12-16): la ventana «por vencer» es la de
            // la casa — 7 días en TODA la app, también en
            // Listas. Queda sin efecto la excepción de 3 días
            // de 136-248: anillo y chip usan la constante
            // única, como el resto de superficies.
            umbralPorVencer: kVentanaPorVencerDias,
            // 1.36 (136-244): en las pestañas de atrasados
            // toda fila reserva el alto de la barra, la
            // lleve o no (alto único por pestaña).
            // F2G-16 (122-11): en la cola sin fecha la
            // antigüedad es null por definición: no se reserva
            // el alto de una barra que nunca se pinta.
            // 1.50 (B4a-12): la barra de antigüedad solo
            // existe en las pestañas de atrasados (2 y 3);
            // en Hoy/Por vencer se reservaban 10 dp por
            // fila para una barra que nunca se pinta.
            reservarBarra: esColaCobro && !enCola && pestana >= 2,
            // 1.25 T46: en las pestañas de atrasados, la
            // barra de antigüedad (los sin fecha no la
            // llevan: sin fecha no hay antigüedad).
            diasAtraso: esColaCobro && !enCola
                ? -(diasRestantes(c['pagado_hasta'] as String?) ?? 0)
                : null,
            // 1.25 T116 (F1-26): chip de texto con el día
            // del aviso, junto al borde verde de siempre.
            avisoChip: avisado && _avisadoEl[id] != null
                ? 'Avisado · ${_avisadoEl[id]!.day.toString().padLeft(2, '0')}/${_avisadoEl[id]!.month.toString().padLeft(2, '0')}'
                : null,
            origenHero: 'listas',
            onTap: () => Navigator.of(context)
                .push(RutaIron(
                    builder: (_) => FichaScreen(
                        clienteId: id, origenHero: 'listas')))
                .then((_) {
                  _cargar();
                  // E3 (C5-02): de la ficha se puede venir
                  // de cobrar o de avisar: el contenedor
                  // recuenta su insignia al volver.
                  widget.alCambiarDatos?.call();
                }),
            // 1.28 (M4-B1): pulsación larga = menú de
            // acciones de acceso del helper compartido
            // (solo dueño: el dominio de accesos es suyo).
            onLongPress: AuthService().isOwner
                ? () => _menuAccesoLista(c)
                : null,
            trailing: sinAccionesVencimiento
                ? null
                : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // A10-21·f: la campana de aviso NO sale para
                // la Casa ni los pausados en NINGUNA pestaña
                // (la misma regla que _siguienteAvisable; en
                // «Al día» el trailing entero ya era null).
                // El botón de cobro NO se toca.
                if (!esCuentaCasa(c) && !_pausados.contains(id))
                // Botón avisar (toggle)
                    IconButton(
                      icon: Icon(
                          avisado
                              ? Icons.check_circle_rounded
                              : Icons
                                  .notifications_rounded,
                          color: avisado
                              ? AppColores.exito
                              : AppColores.textoSecundario(
                                  context)),
                      tooltip: avisado
                          ? 'Avisado (toca para quitar)'
                          : 'Marcar como avisado',
                      onPressed: () async {
                        if (avisado) {
                          // 1.36 (136-258): desmarcar lleva
                          // Deshacer en el propio snack — un
                          // toque accidental sobre el ✓ ya no
                          // devuelve al cliente a la cola sin
                          // vía de vuelta (asimetría con el
                          // cobro y con quitar vista, cerrada).
                          final fechaPrevia = _avisadoEl[id];
                          // A10-19·f: desmarcar también va
                          // capturado: un fallo no aborta el
                          // gesto ni se anuncia como hecho.
                          try {
                            await LocalDb.instance
                                .desmarcarAvisado(id);
                          } catch (e) {
                            AppLog.error(
                                'listas', 'desmarcar_avisado_fallo',
                                d: '$e');
                            if (mounted) {
                              mostrarSnack(context,
                                  'No se pudo quitar la marca de avisado',
                                  significado: SignificadoChip.error);
                            }
                            return;
                          }
                          if (mounted) {
                            mostrarSnack(context,
                                'Marca de avisado quitada para ${c['nombre']}',
                                significado: SignificadoChip.exito,
                                accion: 'Deshacer',
                                alAccion: () async {
                                  // A10-19·f: el Deshacer también
                                  // captura su marca.
                                  try {
                                    await LocalDb.instance.marcarAvisado(id,
                                        pagadoHasta:
                                            c['pagado_hasta'] as String?);
                                  } catch (e) {
                                    AppLog.error('listas',
                                        'deshacer_avisado_fallo',
                                        d: '$e');
                                    return;
                                  }
                                  if (!mounted) return;
                                  setState(() {
                                    _avisados.add(id);
                                    if (fechaPrevia != null) {
                                      _avisadoEl[id] = fechaPrevia;
                                    }
                                    _refrescarConteosAvisados();
                                  });
                                  widget.alCambiarDatos?.call();
                                });
                            setState(() {
                              _avisados.remove(id);
                              _avisadoEl.remove(id);
                              _refrescarConteosAvisados();
                            });
                            // E3 (C5-02): desmarcar también
                            // cambia la cifra de la insignia.
                            widget.alCambiarDatos?.call();
                          }
                        } else {
                          await _avisarEnCadena(listaCadena, iCadena);
                        }
                      },
                    ),
                // Botón cobro rápido (naranja circular)
                // 1.25 T116 (F1-23): con Tooltip — era la
                // acción principal de la pantalla y la única
                // sin nombre (el botón de avisar sí lo tenía).
                // 1.37 (CAMPO-G6): el patrón visual vive en
                // BotonCobroRapidoFila (componentes.dart),
                // compartido con el Directorio — mismo botón,
                // mismo flujo (_pagoRapido de esta pantalla).
                BotonCobroRapidoFila(
                    onPressed: () => _pagoRapido(c)),
              ],
                ),
              ),
            ),
            ),
          );
          // 1.28 (M4-C6): si esta fila es la del cobro que
          // acaba de guardarse, se sella «Cobrado» y sale
          // animada de la pestaña.
          if (id == _saliendoCobroId) {
            return _FilaSalidaCobro(
              key: ValueKey('saliendo_$id'),
              alCompletar: () => _completarSalidaCobro(id),
              child: filaPintada,
            );
          }
          return filaPintada;
        },
        ),
      ),
    );
    // 1.25 T50: con la sesión de avisos empezada, el
    // progreso va fijo sobre la lista.
    // 1.50 (B4a-15): avisables que quedan en ESTA lista
    // (precalculados con la regla única de la pasada).
    final avisablesRestantes = conteoAvisablesPasada(
        [...rows, ...?cola],
        avisados: _avisados, pausados: _pausados);
    Widget cuerpo = lista;
    // F2G-15 (123-01): el progreso de avisos se dice UNA vez
    // (la barra, con su lectura en semántica) y DESAPARECE al
    // completar — nada de «X de X» permanente al 100 %.
    // 1.50 (B4a-15): el progreso se mide sobre los
    // AVISABLES (avisados + por avisar), no sobre el total
    // de la lista, y se DICE en texto junto a la barra
    // (antes la barra de 5 dp iba sin texto visible).
    final totalAvisable = avisadosLista + avisablesRestantes;
    if (avisadosLista > 0 && avisablesRestantes > 0) {
      cuerpo = Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    label: '$avisadosLista de $totalAvisable avisados',
                    child: ClipRRect(
                      borderRadius:
                          BorderRadius.circular(AppRadio.sm),
                      child: LinearProgressIndicator(
                        value: totalAvisable > 0
                            ? avisadosLista / totalAvisable
                            : 0,
                        minHeight: 5,
                        backgroundColor: AppColores.borde(context),
                        color: AppColores.exito,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppEspacio.sm),
                Text('$avisadosLista de $totalAvisable avisados',
                    style: AppTexto.metadato),
              ],
            ),
          ),
          Expanded(child: lista),
        ],
      );
    }
    // A10-07·f (LIM): fuera el banner fijo de recarga
    // fallida que vivía aquí — DUPLICABA el aviso que
    // _lista ya pinta dentro de cada pestaña (la fila
    // «Datos desactualizados…» con su Reintentar cuando
    // hay filas, y el EstadoVacio «No se pudo cargar esta
    // lista» con su Reintentar cuando no las hay): con una
    // recarga fallida se veían DOS avisos equivalentes con
    // DOS «Reintentar». Queda uno solo, el de la lista.
    // 1.28 (M4-B5): en las pestañas de cobro, la pasada
    // guiada de avisos se ofrece arriba mientras quede
    // alguien sin avisar EN LO VISIBLE: un toque arranca
    // la cadena (que sigue siendo toque a toque).
    // 1.50 (B4a-15): el botón cuenta avisables, no
    // «total − avisados» (que incluía Casa, pausados y
    // sin teléfono, inavisables por diseño).
    final sinAvisar = avisablesRestantes;
    if (esColaCobro && sinAvisar > 0) {
      cuerpo = Column(
        children: [
          // 1.35 (CAMPO-3): el botón se recoge con la pila
          // (misma señal _pilaVisible): al bajar por la
          // lista de cobro cede también su alto, y vuelve
          // al subir — no se elimina, queda a un gesto.
          AnimatedSize(
            duration: AppMovimiento.media,
            curve: AppMovimiento.curvaSuave,
            alignment: Alignment.topCenter,
            child: _pilaVisible
                ? Padding(
                    padding:
                        const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        // 1.37 (HOME-D2): tonal de verdad.
                        style: AppTema.estiloBotonTonal(context),
                        icon: const Icon(
                            Icons.notifications_rounded,
                            size: 18),
                        label: Text(sinAvisar == 1
                            ? 'Avisar al que falta (uno a uno)'
                            : 'Avisar a los $sinAvisar sin avisar '
                                '(uno a uno)'),
                        onPressed: () => _avisarPestana(rows, cola),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          Expanded(child: cuerpo),
        ],
      );
    }
    return cuerpo;
  }
}

/// 1.28 (M4-C1/C6): número que CUENTA hasta su valor al
/// aparecer y se mueve con cuenta animada cuando el valor
/// cambia (las pestañas de Listas y la cabecera «≈ por
/// cobrar»). Con «reducir movimiento» activo, el valor se
/// pinta directo. El constructor recibe el valor actual
/// del frame ya animado.
class _NumeroAnimado extends StatefulWidget {
  final double valor;
  final Widget Function(BuildContext, double) builder;
  const _NumeroAnimado({required this.valor, required this.builder});

  @override
  State<_NumeroAnimado> createState() => _NumeroAnimadoState();
}

class _NumeroAnimadoState extends State<_NumeroAnimado>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: AppMovimiento.larga);
    // F2G-16 (123-05): el conteo NO arranca de 0 — durante la
    // animación se leerían cifras que no son el dato.
    _anim = Tween<double>(begin: widget.valor, end: widget.valor)
        .animate(CurvedAnimation(
            parent: _ctrl, curve: AppMovimiento.curvaSuave));
    _ctrl.forward();
  }

  @override
  void didUpdateWidget(_NumeroAnimado oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.valor != widget.valor) {
      _anim = Tween<double>(begin: _anim.value, end: widget.valor)
          .animate(CurvedAnimation(
              parent: _ctrl, curve: AppMovimiento.curvaSuave));
      _ctrl
        ..reset()
        ..forward();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) {
      return widget.builder(context, widget.valor);
    }
    // 1.36 H-B2 (136-587): el ancho de la pestaña queda
    // RESERVADO por el rótulo final (invisible debajo): el
    // contador anima sin que la barra baile de ancho.
    return Stack(
      alignment: Alignment.centerLeft,
      children: [
        Visibility(
          visible: false,
          maintainSize: true,
          maintainState: true,
          maintainAnimation: true,
          child: widget.builder(context, widget.valor),
        ),
        AnimatedBuilder(
          animation: _anim,
          builder: (ctx, _) => widget.builder(ctx, _anim.value),
        ),
      ],
    );
  }
}

/// 1.28 (M4-C6): la fila del cobro recién guardado — se
/// sella «✓ Cobrado» sobre la fila (sin botones: la fila
/// ya no acepta toques) y luego se pliega hasta salir de
/// la pestaña; al completar avisa para que la pantalla la
/// retire de sus listas. Con «reducir movimiento», la
/// salida es inmediata tras el sello.
class _FilaSalidaCobro extends StatefulWidget {
  final Widget child;
  final VoidCallback alCompletar;
  const _FilaSalidaCobro(
      {super.key, required this.child, required this.alCompletar});

  @override
  State<_FilaSalidaCobro> createState() => _FilaSalidaCobroState();
}

class _FilaSalidaCobroState extends State<_FilaSalidaCobro>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _tamano;
  bool _sello = false;
  bool _avisado = false;
  // Higiene (Argón): el retardo de 520 ms es un Timer con
  // dueño, cancelable en dispose — no un Future.delayed
  // huérfano.
  Timer? _temporizadorSalida;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        // 1.35 (UI-13): duración por el token.
        vsync: this, duration: AppMovimiento.larga);
    _tamano = Tween<double>(begin: 1, end: 0).animate(
        CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 1.36 H-B2 (136-587): con «Reducir movimiento» la
      // salida se completa tras ESTE frame, sin esperar los
      // 520 ms del sello.
      if (MediaQuery.of(context).disableAnimations) {
        // F2G-16 (123-07): con movimiento reducido el sello se
        // muestra FIJO un instante antes de completar — la fila
        // no sale sin su confirmación «Cobrado».
        setState(() => _sello = true);
        _temporizadorSalida =
            Timer(const Duration(milliseconds: 520), () {
          if (mounted) _completar();
        });
        return;
      }
      setState(() => _sello = true);
      _temporizadorSalida =
          Timer(const Duration(milliseconds: 520), () {
        if (!mounted) return;
        _ctrl.forward().whenComplete(_completar);
      });
    });
  }

  void _completar() {
    if (_avisado) return;
    _avisado = true;
    widget.alCompletar();
  }

  @override
  void dispose() {
    _temporizadorSalida?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizeTransition(
      sizeFactor: _tamano,
      alignment: Alignment.topCenter,
      child: Stack(
        children: [
          IgnorePointer(child: widget.child),
          if (_sello)
            Positioned.fill(
              child: AnimatedOpacity(
                opacity: _sello ? 1 : 0,
                duration: AppMovimiento.media,
                child: Container(
                  color: AppColores.exito.withValues(alpha: 0.14),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.check_circle_rounded,
                          color: AppColores.exito, size: 22),
                      const SizedBox(width: 6),
                      Text('Cobrado',
                          style: AppTexto.subtitulo.copyWith(
                              color: AppColores.exitoOscuro,
                              fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}


/// Diálogo del nombre de la vista (Panel 12): controlador
/// propio con dispose, como manda el estándar de la casa.
class _DialogoNombreVista extends StatefulWidget {
  const _DialogoNombreVista();

  @override
  State<_DialogoNombreVista> createState() =>
      _DialogoNombreVistaState();
}

class _DialogoNombreVistaState extends State<_DialogoNombreVista> {
  final _ctrl = TextEditingController();

  // 1.26 (auditoría de botones, BAJA): error dentro del
  // diálogo — antes «Guardar» con el nombre vacío cerraba
  // sin guardar y sin avisar (parecía que había guardado).
  String? _error;

  void _guardar() {
    if (_ctrl.text.trim().isEmpty) {
      setState(() => _error = 'Ponle un nombre a la vista');
      return;
    }
    // F2G-16 (123-09): se devuelve el texto RECORTADO que se
    // validó, no el tecleo crudo.
    Navigator.pop(context, _ctrl.text.trim());
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 1.35 (UI-12, oleada 1): con el diálogo de la casa.
    return DialogoApp(
      titulo: 'Guardar vista',
      contenido: TextField(
        controller: _ctrl,
        autofocus: true,
        maxLength: 30,
        decoration: InputDecoration(
          hintText: 'Ej. Deudores del lunes',
          helperText: 'Guarda la pestaña, el orden y la búsqueda actuales',
          errorText: _error,
        ),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _guardar(),
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        // 1.36 H-B2 (136-586): la acción principal del
        // diálogo es un FilledButton, no un texto más.
        FilledButton(
            onPressed: _guardar,
            child: const Text('Guardar')),
      ],
    );
  }
}
