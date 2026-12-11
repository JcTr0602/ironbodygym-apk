/// Auditoría (v1.3.7): registro útil de quién hizo qué.
///
/// Rediseño: los tipos técnicos de operación se traducen a lenguaje
/// humano, siempre se muestra la persona afectada, y las operaciones
/// se agrupan por día con encabezados.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../actividad_cliente.dart' show ActividadClienteService;
import '../auth.dart';
import '../errores_sync.dart';
import '../cliente_protegido.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../tiempo.dart';
import 'actividad_cliente.dart';
import 'app_bar.dart';
import 'auditoria_persona.dart';
import 'cola.dart' show etiquetaEstadoOp;
import 'diseno.dart';
import 'ficha.dart';
import 'componentes.dart';
import 'skeleton.dart';
import 'widgets.dart';
import '../app_log.dart';

/// v1.6.0 (pedido de Jc): filtro de la Auditoría. La pantalla ABRE
/// en [otrosYAlertas]: lo de OTROS actores más las operaciones
/// sensibles o rechazadas vengan de donde vengan; lo rutinario
/// propio no ocupa la vista inicial, pero queda a un toque en
/// «Todo» o «Solo mías».
enum FiltroAuditoria { otrosYAlertas, todo, soloMias }

/// SL-X2 (G08-7): la etiqueta de estado de una op en la
/// Auditoría. Las cuatro conocidas de esta pantalla
/// conservan su texto; TODAS las demás pasan por el
/// traductor de la casa ([etiquetaEstadoOp], en cola.dart)
/// — antes la rama por defecto devolvía la clave cruda
/// (`enviada`, `necesita_revision` salían tal cual a
/// pantalla). Lo que ni el traductor conoce se lee
/// «Estado registrado», nunca la clave.
String etiquetaEstadoAuditoria(String estado) {
  switch (estado) {
    case 'aplicada':
      return 'Sincronizada';
    case 'pendiente':
      return 'Pendiente de sync';
    case 'rechazada':
      return 'Rechazada por el servidor';
    case 'error':
      return 'Error al subir';
    default:
      final traducida = etiquetaEstadoOp(estado);
      return traducida == estado ? 'Estado registrado' : traducida;
  }
}

/// Decodifica el payload (JSON) de una op de la cola local.
Map<String, dynamic> payloadDeOp(Map<String, dynamic> op) {
  try {
    final p = op['payload'];
    if (p is String) return Map<String, dynamic>.from(jsonDecode(p));
    if (p is Map) return Map<String, dynamic>.from(p);
  } catch (_) {}
  return {};
}

/// Actor que la lista ya muestra. PRECEDENCIA (Ronda 17 M1-H3):
/// la firma NUMÉRICA manda sobre el texto: una op con
/// registrado_por numérico de OTRA sesión es «Otro usuario»
/// aunque traiga un campo de texto con un nombre. Sin firma
/// numérica ajena, se muestra el nombre guardado en el payload
/// (registrado_por/registrado_por_nombre/usuario/username).
/// «Este dispositivo» solo cuando la op no trae actor (nació
/// en este teléfono).
String actorDeOp(Map<String, dynamic> op, {int? miTelegramId}) {
  final p = payloadDeOp(op);
  final idNum = actorIdNumericoDeOp(op);
  if (idNum != null && miTelegramId != null && idNum != miTelegramId) {
    return 'Otro usuario';
  }
  for (final k
      in ['registrado_por', 'registrado_por_nombre', 'usuario', 'username']) {
    final v = p[k];
    if (v is String && v.isNotEmpty) return v;
  }
  return 'Este dispositivo';
}

/// Normaliza un nombre de actor para COMPARAR: recorta espacios,
/// pasa a minúsculas y quita un sufijo « (APK)» si el dato lo trae
/// pegado al nombre (así se compara la firma de la op contra el
/// nombre de la sesión sin que un sufijo arruine la igualdad).
String normalizarActor(String actor) {
  var a = actor.trim().toLowerCase();
  const sufijo = ' (apk)';
  if (a.endsWith(sufijo)) {
    a = a.substring(0, a.length - sufijo.length).trim();
  }
  return a;
}

/// La firma de actor que la op TRAE en su payload: el valor con el
/// que la app estampa quién la creó — `registrado_por` cuando es
/// texto, o `registrado_por_nombre` (p. ej. venta de suplemento con
/// inscripción). `registrado_por` numérico (telegram_id) no es un
/// nombre: no cuenta como firma de TEXTO aquí (ver
/// [actorIdNumericoDeOp] para la firma numérica). Devuelve null si
/// la op no trae firma de texto.
String? actorFirmaDeOp(Map<String, dynamic> op) {
  final p = payloadDeOp(op);
  for (final k in ['registrado_por', 'registrado_por_nombre']) {
    final v = p[k];
    if (v is String && v.trim().isNotEmpty) return v;
  }
  return null;
}

/// La firma NUMÉRICA de actor que la op trae en su payload: el
/// telegram_id con el que la app estampa quién la creó (p. ej.
/// `pago_diario` guarda `registrado_por` numérico). Solo cuenta
/// `registrado_por` como int/num; un String en esa clave es un
/// nombre (lo cubre [actorFirmaDeOp]). Devuelve null si la op no
/// trae firma numérica.
int? actorIdNumericoDeOp(Map<String, dynamic> op) {
  final v = payloadDeOp(op)['registrado_por'];
  if (v is int) return v;
  if (v is num) return v.toInt();
  return null;
}

/// 1.39 (G11-02): la firma NUMÉRICA que la op trae en su COLUMNA
/// `telegram_id` de ops_queue (la estampa queueOp con la sesión
/// que creó la op). Es la identidad persistida más fiable: los
/// tipos que no firman el payload (anular pago, liquidar,
/// administrar usuarios…) SÍ llevan esta columna. Devuelve null
/// si la fila no trae columna o no es legible.
int? actorIdColumnaDeOp(Map<String, dynamic> op) {
  final v = op['telegram_id'];
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

/// ¿La op es «mía»? La cola local (ops_queue) SOLO contiene ops
/// nacidas en este teléfono, así que «de otro dispositivo» no se
/// puede inferir: la distinción real es por ACTOR.
///
/// - Con firma de texto: es mía si coincide con [miActor] — el nombre
///   con el que la sesión de este teléfono firma sus ops
///   (AuthService.displayName, el mismo valor que la app estampa en
///   `registrado_por_nombre`). Si la op trae actor y no hay sesión
///   con quién comparar (miActor null), no se puede acreditar como
///   mía: cuenta como de otro.
/// - Con firma numérica (telegram_id): es mía SOLO si coincide con
///   [miTelegramId], la identidad numérica de la sesión actual
///   (AuthService.telegramId). La sesión puede haber cambiado en el
///   mismo teléfono con ops pendientes en la cola (el cierre de
///   sesión las conserva a propósito), así que un id numérico que no
///   coincide es de OTRO actor aunque la op haya nacido aquí. Si no
///   hay identidad numérica de sesión con la que comparar
///   (miTelegramId null), no se acredita como propia: cuenta como
///   de otro (conservador: visible en «Otros y alertas», nunca
///   oculta).
/// - Sin firma alguna: la op nació sin actor en este teléfono → mía.
///   SOLO con el comportamiento por defecto: los contextos de
///   Auditoría y de autoría (G11-02/G15-05) pasan
///   [sinFirmaEsMia] = false y fallan CERRADO (sin firma = de
///   nadie: no se ve, no suma, no se cancela).
bool esOpMia(Map<String, dynamic> op,
    {String? miActor, int? miTelegramId, bool sinFirmaEsMia = true}) {
  // 1.39 (G11-02): la COLUMNA telegram_id manda sobre el payload:
  // es la identidad que queueOp estampó al crear la op y la
  // traen también los tipos que no firman el payload.
  final idCol = actorIdColumnaDeOp(op);
  if (idCol != null) {
    if (miTelegramId == null) return false;
    return idCol == miTelegramId;
  }
  // Ronda 17 M1-H3: la firma numérica manda. Si la op trae
  // telegram_id, decide él solo: un texto con mi nombre no
  // convierte en mía una op firmada por otro id.
  final idNum = actorIdNumericoDeOp(op);
  if (idNum != null) {
    if (miTelegramId == null) return false;
    return idNum == miTelegramId;
  }
  final firma = actorFirmaDeOp(op);
  if (firma != null) {
    if (miActor == null || miActor.trim().isEmpty) return false;
    return normalizarActor(firma) == normalizarActor(miActor);
  }
  return sinFirmaEsMia;
}

/// 1.39 (G11-02, raíz compartida con G15-05): «es mía» para los
/// contextos de Auditoría y de autoría — lee la columna
/// `telegram_id` (vía [esOpMia]) y falla CERRADO sin firma:
/// una op sin identidad acreditada no es de nadie.
bool esOpMiaAuditoria(Map<String, dynamic> op,
        {String? miActor, int? miTelegramId}) =>
    esOpMia(op,
        miActor: miActor, miTelegramId: miTelegramId, sinFirmaEsMia: false);

/// ¿La op es de OTRO actor? (trae una firma distinta de la mía).
bool esOpDeOtro(Map<String, dynamic> op,
        {String? miActor, int? miTelegramId}) =>
    !esOpMia(op, miActor: miActor, miTelegramId: miTelegramId);

/// Tipos sensibles para el dueño: dinero, vencimientos y
/// eliminaciones. (La edición de cliente solo cuenta como alerta
/// cuando toca el vencimiento — ver [esOpAlerta].)
const tiposOpSensibles = <String>{
  // Dinero
  'pago_mensual',
  'pago_diario',
  'editar_pago',
  'anular_pago',
  'editar_pago_diario',
  'anular_pago_diario',
  'gasto',
  'venta_suplemento',
  'anular_venta_suplemento',
  'inscripcion_venta_suplemento',
  // 1.39 (fusión · hueco adyacente de Hydrogen H2-03,
  // anotado en la adjudicación H1+H2 para el cierre de
  // versión): la venta de servicio, su reverso y el saldo
  // de un fiado son dinero — ya entraron en
  // `tiposOpDineroCola` por H2-03; aquí faltaban, y una
  // op aplicada de estos tipos pasaba por Auditoría sin
  // marcarse alerta ni listarse en el detalle sensible.
  'venta_servicio',
  'revertir_venta_servicio',
  'saldar_fiado_suplemento',
  'confirmar_entrega',
  'liquidar_caja',
  // Vencimientos / estado de la membresía
  'cambiar_estado',
  'regalar_mes',
  'regalar_mes_cumpleanos',
  // Eliminaciones
  'eliminar_cliente',
  'eliminar_foto',
  'eliminar_suplemento',
};

/// ¿Es una «alerta» para el dueño? Tipo sensible, edición que toca
/// el vencimiento (pagado_hasta) u op rechazada/error del servidor.
bool esOpAlerta(Map<String, dynamic> op) {
  final estado = '${op['estado']}';
  if (estado == 'rechazada' ||
      estado == 'error' ||
      estado == 'necesita_revision') {
    return true;
  }
  final tipo = '${op['tipo']}';
  if (tiposOpSensibles.contains(tipo)) return true;
  if (tipo == 'editar_cliente' &&
      payloadDeOp(op).containsKey('pagado_hasta')) {
    return true;
  }
  return false;
}

/// 1.32 (Oleada 2 Fase 2 · G-80): resumen de la cabecera de
/// día de la Auditoría, con la plantilla del Día de Servicios:
/// cuántas operaciones VISIBLES trae el grupo y cuántas de
/// ellas son alerta (tipo sensible o estado de fallo, según
/// [esOpAlerta]). Función pura.
({int operaciones, int alertas}) resumenDiaAuditoria(
    List<Map<String, dynamic>> ops) {
  var alertas = 0;
  for (final op in ops) {
    if (esOpAlerta(op)) alertas++;
  }
  return (operaciones: ops.length, alertas: alertas);
}

/// Texto de totales de la cabecera de día (plantilla):
/// «N operaciones» y, solo si las hay, «· M alertas», con su
/// singular cuando toca. Función pura.
String textoTotalesDiaAuditoria(
    ({int operaciones, int alertas}) r) {
  final ops = r.operaciones == 1
      ? '1 operación'
      : '${r.operaciones} operaciones';
  if (r.alertas == 0) return ops;
  return '$ops · ${r.alertas} '
      'alerta${r.alertas == 1 ? '' : 's'}';
}

/// Visibilidad de una op según el filtro elegido y el actor de la
/// sesión ([miActor]: AuthService.displayName; [miTelegramId]:
/// AuthService.telegramId). Función pura.
/// ¿El nombre de un payload pertenece a un cliente protegido?
/// (Top-level, testeable.) Los nombres se normalizan a minúsculas
/// sin espacios extremos; la comparación es exacta tras normalizar.
/// Un nombre compartido por un protegido y un no protegido se
/// enmascara en ambos: ante la duda, la privacidad manda.
bool esNombreProtegido(String? nombre, Set<String> protegidos) {
  if (nombre == null) return false;
  final n = nombre.trim().toLowerCase();
  return n.isNotEmpty && protegidos.contains(n);
}

bool opVisibleEnAuditoria(Map<String, dynamic> op, FiltroAuditoria filtro,
    {String? miActor, int? miTelegramId}) {
  switch (filtro) {
    case FiltroAuditoria.todo:
      return true;
    case FiltroAuditoria.soloMias:
      // G11-02: en Auditoría, sin firma = de nadie (fail-closed).
      return esOpMiaAuditoria(op,
          miActor: miActor, miTelegramId: miTelegramId);
    case FiltroAuditoria.otrosYAlertas:
      // Sin cambio (G11-02 solo endurece «Solo mías» y los
      // KPI): una op sin firma no se presenta como «de otro»
      // sin evidencia — sale de «Solo mías» por fail-closed y
      // aquí solo entra si es alerta.
      return esOpDeOtro(op, miActor: miActor, miTelegramId: miTelegramId) ||
          esOpAlerta(op);
  }
}

/// 1.49 (A10-02·n): datos de una op derivados UNA vez al
/// anexar su bloque en `_cargarBloque` (tras precargar
/// nombres/protegidos): payload decodificado, actor,
/// detalle en lenguaje humano, alerta, «mía»/«de otro»,
/// cliente y día. Antes, cada predicado volvía a
/// decodificar el JSON del payload — una op pasaba por
/// esOpMia/actorDeOp varias veces en el filtrado de cada
/// build y otra vez al pintar su tarjeta, en cada rebuild
/// y cada tecla de búsqueda. Los valores son los de las
/// mismas funciones puras de siempre, calculados una vez.
class _OpDerivada {
  final Map<String, dynamic> payload;
  final String usuario;
  final String detalle;
  final bool alerta;
  final bool miaAuditoria;
  final bool deOtro;
  final int? clienteId;
  final String dia;
  const _OpDerivada({
    required this.payload,
    required this.usuario,
    required this.detalle,
    required this.alerta,
    required this.miaAuditoria,
    required this.deOtro,
    required this.clienteId,
    required this.dia,
  });
}

class AuditoriaScreen extends StatefulWidget {
  // 1.25 T112: embebida = pestaña del Centro de control.
  final bool embebida;

  /// 1.29 (Oleada 8, FB-23): servicio de la sección
  /// «Actividad en la app de clientes» (costura de test;
  /// por defecto, el real contra la RPC).
  final ActividadClienteService? servicioActividad;
  const AuditoriaScreen(
      {super.key, this.embebida = false, this.servicioActividad});

  @override
  State<AuditoriaScreen> createState() => _AuditoriaScreenState();
}

class _AuditoriaScreenState extends State<AuditoriaScreen> {
  List<Map<String, dynamic>> _ops = [];
  bool _cargando = true;
  // v1.6.0 (Jc): la vista inicial es «Otros y alertas».
  FiltroAuditoria _filtro = FiltroAuditoria.otrosYAlertas;

  /// Módulo 6 (1.19): filtros rápidos — solo hoy y por entrenador
  /// (el dueño elige el actor; sin elegir, todos). Se combinan con
  /// [_filtro]: primero el filtro de actor base, luego estos.
  bool _soloHoy = false;
  String? _actorFiltro;
  // Nombre con el que la sesión de ESTE teléfono firma sus ops
  // (AuthService.displayName): contra él se clasifica cada op como
  // «mía» o «de otro» (la cola local solo trae ops de este
  // teléfono; la distinción es por actor, no por dispositivo).
  String? _miActor;
  // Identidad numérica (telegram_id) de la sesión actual: contra
  // ella se comparan las ops firmadas solo con registrado_por
  // numérico (p. ej. pago_diario). Sin ella, una firma numérica no
  // se acredita como propia.
  int? _miTelegramId;
  /// 1.49 (A10-02·n): payload decodificado y datos
  /// derivados por op (clave: la propia fila, por
  /// identidad), calculados al anexar cada bloque.
  final Map<Map<String, dynamic>, Map<String, dynamic>> _payloadPorOp =
      {};
  final Map<Map<String, dynamic>, _OpDerivada> _derivadas = {};
  // cliente_id -> nombre (caché)
  final Map<int, String> _nombres = {};
  // cliente_id -> foto_path local (caché)
  final Map<int, String?> _fotos = {};

  /// (1.36 H-B4 136-1019) existencia de la foto PRECARGADA
  /// en la carga (async), no existsSync por tarjeta en el
  /// build.
  final Set<int> _fotosExisten = {};
  // cliente_id de clientes protegidos (Ronda 17 M1-H2): de ellos
  // no se precarga nombre ni foto y _detalle no muestra datos.
  final Set<int> _protegidosIds = {};
  // Nombres normalizados (minúsculas) de clientes protegidos del
  // espejo: para ops cuyo payload NO trae cliente_id (inscribir),
  // donde la máscara por id no puede cubrir (Argón Gmail_1-14 #1).
  final Set<String> _protegidosNombres = {};
  // Espejo de clientes por id, cargado una vez por _cargar y
  // reutilizado por los bloques siguientes («Ver más»).
  Map<int, Map<String, dynamic>> _porId = {};
  bool _esDueno = false;

  // 1.29 (Oleada 6, FB-16): el río se carga POR BLOQUES con
  // cursor estable (creada_ts + rowid, LocalDb.opsAuditoriaBloque)
  // en vez del techo fijo de 100 de recentOps: en un día con
  // más de 100 operaciones, la mañana quedaba inalcanzable y
  // el contador de la tarjeta contaba solo lo cargado como si
  // fuera el día entero. [_totalHoy] es el denominador real.
  static const int _tamBloque = 100;
  ({String ts, int rowid})? _cursor;
  bool _hayMas = false;
  bool _cargandoMas = false;
  int _totalHoy = 0;

  // 1.29 (Oleada 6, FB-16): búsqueda por nombre de cliente o
  // tipo dentro de lo CARGADO (no promete lo que aún no bajó:
  // el botón «Ver más antiguas» amplía el universo buscable).
  final _busquedaCtrl = TextEditingController();
  String _busqueda = '';

  /// 1.36 H-C3 (136-1023, GF-058): debounce de la búsqueda
  /// (antes cada tecla reconstruía la lista entera).
  Timer? _busquedaDebounce;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _busquedaDebounce?.cancel();
    _busquedaCtrl.dispose();
    super.dispose();
  }

  /// 1.36 H-C3 (136-1016, GF-051): el último fallo de
  /// carga, VISIBLE (antes solo bitácora: la pantalla se
  /// quedaba con «Sin operaciones» o datos viejos mudos).
  String? _falloCarga;

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    // 1.39 (G11-08): el fallo se asigna/limpia DENTRO del
    // setState final que repinta — antes se limpiaba fuera de
    // setState DESPUÉS de que _cargarDatos ya había bajado
    // _cargando, y el finally no repintaba: tras un Reintentar
    // exitoso la pantalla seguía mostrando el error viejo.
    var exito = false;
    Object? fallo;
    try {
      await _cargarDatos();
      exito = true;
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      fallo = e;
    } finally {
      if (mounted) {
        setState(() {
          _cargando = false;
          _falloCarga = exito ? null : mensajeErrorAmable(fallo!);
        });
      }
    }
  }

  Future<void> _cargarDatos() async {
    setState(() => _cargando = true);
    // El actor de la sesión: el mismo displayName que la app
    // estampa como registrado_por_nombre al crear ops, y el
    // telegram_id numérico con el que estampa registrado_por.
    try {
      _miActor = AuthService().displayName;
      _miTelegramId = AuthService().telegramId;
    } catch (_) {
      _miActor = null;
      _miTelegramId = null;
    }
    // Ronda 17 M1-H1 (decisión Jc 2026-10-28): un no-dueño solo
    // ve lo suyo. Fail-closed: sin dueño confirmado, se recorta.
    _esDueno = false;
    try {
      _esDueno = AuthService().isOwner;
    } catch (_) {
      _esDueno = false;
    }
    // 1.36 H-C3 (136-1021, GF-056): cada carga limpia
    // TAMBIÉN nombres y fotos (antes solo los protegidos:
    // un cliente renombrado o con foto nueva seguía con el
    // dato viejo toda la sesión).
    _nombres.clear();
    _fotos.clear();
    _fotosExisten.clear();
    // A10-02·n: las derivadas se recalculan por bloque.
    _payloadPorOp.clear();
    _derivadas.clear();
    // Precargar nombres y fotos de clientes mencionados
    final clientes = await LocalDb.instance.allMirror('clientes');
    // G-A-64: parseo tolerante (patrón de
    // panel_premios_clientes) — el cast duro `(c['id'] as
    // int)` tumbaba TODA la carga si una fila del espejo
    // traía el id como texto o ilegible; la fila mala se
    // salta y el resto carga.
    _porId = <int, Map<String, dynamic>>{};
    for (final c in clientes) {
      final id =
          (c['id'] as num?)?.toInt() ?? int.tryParse('${c['id'] ?? ''}');
      if (id == null) continue; // fila ilegible: se salta
      _porId[id] = c;
    }
    _protegidosIds.clear();
    _protegidosNombres.clear();
    // Argón Gmail_1-14 #1: el set de nombres protegidos se arma
    // de TODO el espejo, no solo de las ops visibles: una
    // inscripción no trae cliente_id y solo el nombre la delata.
    for (final c in clientes) {
      if (esVistaProtegida(c)) {
        final n = '${c['nombre'] ?? ''}'.trim().toLowerCase();
        if (n.isNotEmpty) _protegidosNombres.add(n);
      }
    }
    // FB-16: el denominador de hoy, sobre el universo visible
    // de esta pantalla (para el no-dueño, solo SUS ops de hoy:
    // la firma de actor no es SQL, se cuenta en Dart).
    final hoy = hoyHabanaIso();
    if (_esDueno) {
      _totalHoy = await LocalDb.instance.contarOpsDelDia(hoy);
    } else {
      final delDia = await LocalDb.instance.opsDelDia(hoy);
      _totalHoy = delDia
          .where((o) => esOpMiaAuditoria(o,
              miActor: _miActor, miTelegramId: _miTelegramId))
          .length;
    }
    _ops = [];
    _cursor = null;
    _hayMas = false;
    await _cargarBloque();
    if (mounted) {
      setState(() {
        if (!_esDueno) _filtro = FiltroAuditoria.soloMias;
        _cargando = false;
      });
    }
  }

  /// FB-16: trae el siguiente bloque del río y lo ANEXA a lo
  /// cargado. El cursor avanza sobre el río CRUDO (antes del
  /// recorte del no-dueño): si avanzara sobre lo visible, un
  /// bloque entero de ops ajenas dejaría el cursor quieto y
  /// «Ver más» giraría en vacío.
  Future<void> _cargarBloque() async {
    final crudas = await LocalDb.instance
        .opsAuditoriaBloque(cursor: _cursor, limite: _tamBloque);
    if (crudas.isNotEmpty) {
      final ultima = crudas.last;
      _cursor = (
        ts: '${ultima['creada_ts'] ?? ''}',
        rowid: (ultima['_rowid'] as num?)?.toInt() ?? 0,
      );
    }
    _hayMas = crudas.length >= _tamBloque;
    // Recorte en carga para no-dueños: así ni los contadores
    // cuentan operaciones ajenas.
    final visibles = _esDueno
        ? crudas
        : crudas
            .where((o) => esOpMiaAuditoria(o,
                miActor: _miActor, miTelegramId: _miTelegramId))
            .toList();
    // A10-02·n: el payload de cada op se decodifica UNA
    // vez, aquí; la precarga y el detalle lo consumen de
    // la caché (_payload), no del JSON crudo.
    for (final op in visibles) {
      _payloadPorOp[op] = payloadDeOp(op);
    }
    _precargarNombres(visibles);
    await _refrescarExistenciaFotos();
    // A10-02·n: derivados por op, DESPUÉS de la precarga
    // (el detalle depende de nombres y protegidos ya
    // resueltos, igual que cuando se calculaba en build).
    for (final op in visibles) {
      final p = _payloadPorOp[op]!;
      _derivadas[op] = _OpDerivada(
        payload: p,
        usuario: actorDeOp(op, miTelegramId: _miTelegramId),
        detalle: _detalle(op),
        alerta: esOpAlerta(op),
        miaAuditoria: esOpMiaAuditoria(op,
            miActor: _miActor, miTelegramId: _miTelegramId),
        deOtro: esOpDeOtro(op,
            miActor: _miActor, miTelegramId: _miTelegramId),
        clienteId: _clienteId(p, '${op['tipo']}'),
        dia: _diaOpCrudo(op),
      );
    }
    _ops = [..._ops, ...visibles];
  }

  Future<void> _verMas() async {
    if (_cargandoMas || !_hayMas) return;
    setState(() => _cargandoMas = true);
    // 1.39 (G11-08): red de error — si la lectura del bloque
    // lanza, el spinner de «ver más» se cierra SIEMPRE y el
    // fallo queda visible en _falloCarga (que la UI pinta
    // también cuando ya hay datos), no girando para siempre.
    try {
      await _cargarBloque();
      if (mounted) setState(() => _falloCarga = null);
    } catch (e) {
      AppLog.error('ui', 'auditoria_ver_mas_fallo', d: '$e');
      if (mounted) {
        setState(() => _falloCarga = mensajeErrorAmable(e));
        // El banner de _falloCarga solo se pinta en el estado
        // vacío: con datos, el aviso sale como snack para que
        // el fallo se vea igual (G11-08).
        mostrarSnack(context,
            'No se pudieron cargar más operaciones: '
            '${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _cargandoMas = false);
    }
  }

  /// (1.36 H-B4 136-1019) verifica en disco (async) las
  /// fotos precargadas que aún no se han comprobado.
  Future<void> _refrescarExistenciaFotos() async {
    for (final e in _fotos.entries) {
      final ruta = e.value;
      if (ruta == null || ruta.isEmpty) continue;
      if (_fotosExisten.contains(e.key)) continue;
      try {
        if (await File(ruta).exists()) _fotosExisten.add(e.key);
      } catch (_) {}
    }
  }

  /// Precarga nombre/foto de los clientes que mencionan las
  /// ops [ops] (las de un bloque recién llegado).
  void _precargarNombres(List<Map<String, dynamic>> ops) {
    for (final op in ops) {
      final p = _payload(op);
      final cid = _clienteId(p, '${op['tipo']}');
      if (cid != null &&
          !_nombres.containsKey(cid) &&
          !_protegidosIds.contains(cid)) {
        final c = _porId[cid];
        if (c != null) {
          // Ronda 17 M1-H2: de un protegido no se precarga ni
          // nombre ni foto (la fila mostraría su avatar).
          if (esVistaProtegida(c)) {
            _protegidosIds.add(cid);
          } else {
            _nombres[cid] = '${c['nombre'] ?? 'Cliente $cid'}';
            _fotos[cid] = c['foto_local'] as String?;
          }
        }
      }
    }
  }

  Map<String, dynamic> _payload(Map<String, dynamic> op) =>
      // A10-02·n: la decodificación única hecha al anexar
      // el bloque; fuera de ese camino, la de siempre.
      _payloadPorOp[op] ?? payloadDeOp(op);

  int? _clienteId(Map<String, dynamic> p, String tipo) {
    // 1.36 H-C3 (136-1018, GF-053): el id sale de
    // `cliente_id`; las claves genéricas ('id', 'cliente')
    // solo valen si el id EXISTE en el espejo de clientes
    // (antes cualquier 'id' de un payload — p. ej. el de un
    // suplemento — abría la ficha de un cliente equivocado).
    int? de(dynamic v) =>
        v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);
    final directo = de(p['cliente_id']);
    if (directo != null) return directo;
    for (final k in ['id', 'cliente']) {
      final n = de(p[k]);
      if (n != null && _porId.containsKey(n)) return n;
    }
    return null;
  }

  /// v1.3.7: traduce el tipo técnico a lenguaje humano.
  /// Delegada a [descripcionOp] (top-level, testeable).
  String _descripcionOp(String tipo) => descripcionOp(tipo);

  /// Describe la operación en lenguaje humano, con la persona afectada.
  String _detalle(Map<String, dynamic> op) {
    // A10-02·n: el detalle derivado al anexar el bloque.
    final derivada = _derivadas[op];
    if (derivada != null) return derivada.detalle;
    final tipo = '${op['tipo']}';
    final p = _payload(op);
    final cid = _clienteId(p, tipo);
    // Ronda 17 M1-H2: de un cliente protegido no se muestra
    // ni nombre, ni monto, ni método, ni campos editados.
    if (cid != null && _protegidosIds.contains(cid)) {
      return 'Cliente protegido';
    }
    // F2F-08 (105-09): sin nombre resuelto no se fabrica el
    // centinela «Cliente N»: la op se describe sin persona.
    final nombreCrudo = cid != null ? _nombres[cid] : null;
    final nombre = (nombreCrudo != null &&
            !nombreCrudo.startsWith('Cliente '))
        ? nombreCrudo
        : null;

    switch (tipo) {
      case 'editar_cliente':
        // 1.25 Panel 9: con foto «antes», la fila enseña el
        // cambio con valores (antes → después).
        final lineasAD = lineasAntesDespues(p);
        if (lineasAD.isNotEmpty) {
          final q = ' (${lineasAD.join('; ')})';
          return nombre != null ? 'Editó a $nombre$q' : 'Edición$q';
        }
        final campos = {
          'nombre': 'nombre',
          'telefono': 'teléfono',
          'carnet': 'carnet',
          'notas': 'notas',
          'sexo': 'sexo',
          'pagado_hasta': 'vencimiento',
        };
        final cambiados = [
          for (final k in p.keys)
            if (campos.containsKey(k)) campos[k]!
        ];
        final q = cambiados.isEmpty ? '' : ' (${cambiados.join(', ')})';
        return nombre != null ? 'Editó a $nombre$q' : 'Edición$q';
      case 'pago_mensual':
      case 'pago_diario':
        final monto = p['monto'];
        final metodo = p['metodo'] ?? 'efectivo';
        final etiqueta =
            tipo == 'pago_mensual' ? 'mensualidad' : 'pago diario';
        // 1.36 H-C3 (136-1022, GF-057): monto formateado
        // con fmtMonto (antes el número crudo: «2000.0»).
        // F2F-08 (105-09): sin monto no se pinta «? CUP»:
        // la frase sale sin importe.
        final montoTxt = monto == null ? '' : ': ${fmtMonto(monto)} CUP';
        return nombre != null
            ? '$nombre pagó $etiqueta$montoTxt ($metodo)'
            : 'Pago de $etiqueta$montoTxt ($metodo)';
      case 'inscribir':
        final n = '${p['nombre'] ?? nombre ?? ''}'.trim();
        if (n.isEmpty) return 'Nueva inscripción';
        // Argón Gmail_1-14 #1: el payload de inscribir NO trae
        // cliente_id, así que la máscara por id de arriba no lo
        // cubre y el nombre real se filtraba en la lista y en el
        // diálogo. Se compara contra los nombres protegidos.
        if (esNombreProtegido(n, _protegidosNombres)) {
          return 'Cliente protegido';
        }
        return 'Se inscribió a $n';
      case 'regalar_mes':
        return nombre != null
            ? 'Se le regaló el mes a $nombre (cortesía)'
            : 'Mes de cortesía regalado';
      case 'regalar_mes_cumpleanos':
        return nombre != null
            ? 'Se le regaló el mes a $nombre (cumpleaños)'
            : 'Mes de cumpleaños regalado';
      case 'confirmar_entrega':
        final monto = p['monto'];
        final quien = '${p['entrenador'] ?? p['nombre'] ?? ''}';
        return quien.isNotEmpty
            ? 'Entrega de $quien confirmada${monto != null ? ': ${fmtMonto(monto)} CUP' : ''}'
            : 'Entrega de efectivo confirmada';
      case 'liquidar_caja':
        final quien = '${p['entrenador_nombre'] ?? ''}';
        return quien.isNotEmpty
            ? 'Caja de $quien liquidada (arqueo)'
            : 'Caja liquidada (arqueo)';
      case 'gasto':
        // 1.36 H-C3 (136-1022, GF-057): fmtMonto.
        // F2F-08 (105-09): sin concepto ni monto no salen
        // «—» ni «? CUP» pintados.
        final concepto = '${p['concepto'] ?? ''}'.trim();
        final montoG = p['monto'];
        return 'Gasto${concepto.isNotEmpty ? ': $concepto' : ''}'
            '${montoG != null ? ' (${fmtMonto(montoG)} CUP)' : ''}';
      case 'venta_suplemento':
        final prod = '${p['suplemento'] ?? p['nombre'] ?? ''}';
        return nombre != null && prod.isNotEmpty
            ? '$nombre compró $prod'
            : (prod.isNotEmpty ? 'Se vendió $prod' : 'Venta de suplemento');
      case 'cierre_turno':
        // F2F-08 (105-09): sin turno no salen paréntesis vacíos.
        final tCierre = '${p['turno'] ?? ''}'.trim();
        return tCierre.isNotEmpty
            ? 'Se cerró el turno ($tCierre)'
            : 'Se cerró el turno';
      case 'apertura_turno':
        final tApertura = '${p['turno'] ?? ''}'.trim();
        return tApertura.isNotEmpty
            ? 'Se abrió el turno ($tApertura)'
            : 'Se abrió el turno';
      case 'admin_usuario':
        final accAdm = '${p['accion'] ?? ''}'.trim();
        final usrAdm = '${p['username'] ?? ''}'.trim();
        return 'Usuario${accAdm.isNotEmpty ? ' $accAdm' : ''}'
            '${usrAdm.isNotEmpty ? ': $usrAdm' : ''}';
      // F2F-08 (105-04): las ops sensibles (anular, eliminar,
      // cambiar estado) enseñan importe y destino también en
      // el detalle: antes caían al genérico sin monto.
      case 'anular_pago':
      case 'anular_venta':
      case 'anular_venta_suplemento':
        final montoA = p['monto'];
        final montoATxt =
            montoA != null ? ': ${fmtMonto(montoA)} CUP' : '';
        return nombre != null
            ? 'Anulación de $nombre$montoATxt'
            : 'Anulación$montoATxt';
      case 'eliminar_cliente':
        return nombre != null
            ? 'Se eliminó a $nombre'
            : 'Se eliminó un cliente';
      case 'cambiar_estado':
        final estadoNuevo = '${p['estado'] ?? p['nuevo_estado'] ?? ''}'
            .trim();
        return nombre != null
            ? 'Estado de $nombre'
                '${estadoNuevo.isNotEmpty ? ' → $estadoNuevo' : ''}'
            : 'Cambio de estado'
                '${estadoNuevo.isNotEmpty ? ' → $estadoNuevo' : ''}';
      default:
        // Para el resto: descripción + persona si la hay.
        final desc = _descripcionOp(tipo);
        return nombre != null ? '$desc — $nombre' : desc;
    }
  }

  String _usuario(Map<String, dynamic> op) =>
      // A10-02·n: el actor derivado al anexar el bloque.
      _derivadas[op]?.usuario ??
      actorDeOp(op, miTelegramId: _miTelegramId);

  /// Día ISO (yyyy-MM-dd) de la operación.
  String _diaOp(Map<String, dynamic> op) =>
      _derivadas[op]?.dia ?? _diaOpCrudo(op);

  String _diaOpCrudo(Map<String, dynamic> op) {
    final s = '${op['creada_ts'] ?? ''}';
    return s.length >= 10 ? s.substring(0, 10) : s;
  }

  /// Encabezado humano del día: Hoy, Ayer o fecha dd/mm/yyyy.
  String _etiquetaDia(String diaIso) {
    final hoy = hoyHabanaIso();
    if (diaIso == hoy) return 'Hoy';
    final ayer = isoHabana(ahoraHabana().subtract(const Duration(days: 1)))
        .substring(0, 10);
    if (diaIso == ayer) return 'Ayer';
    if (diaIso.length >= 10) {
      return '${diaIso.substring(8, 10)}/${diaIso.substring(5, 7)}/${diaIso.substring(0, 4)}';
    }
    return diaIso;
  }

  // 1.34 (C-48 · G-01): los filtros de la Auditoría van
  // PLEGADOS — regla de diseño de Jc: nada de regueros de
  // opciones sueltas ocupando espacio permanente. Las dos
  // filas de chips (alcance + recortes) se resumen en UN botón
  // en la fila del buscador que nombra el estado vigente y
  // abre la hoja de filtros (molde de Actividad).
  String _etiquetaAlcance(FiltroAuditoria f) => switch (f) {
        FiltroAuditoria.otrosYAlertas => 'Otros y alertas',
        FiltroAuditoria.todo => 'Todo',
        FiltroAuditoria.soloMias => 'Solo mías',
      };

  String _resumenFiltrosAuditoria() => resumenFiltrosAuditoriaTxt(
        alcance: _etiquetaAlcance(_filtro),
        soloHoy: _soloHoy,
        actor: _actorFiltro,
      );

  Widget _botonFiltrosAuditoria(bool esDueno) {
    // 1.36 H-C3 (136-1022, GF-057): tooltip con el resumen
    // COMPLETO de filtros (la etiqueta admite 2 líneas y
    // puede elidir la cola).
    return Tooltip(
      message: _resumenFiltrosAuditoria(),
      child: OutlinedButton.icon(
      icon: const Icon(IconosCasa.filtros, size: 16),
      // Yunque 1.34 (C2-5): la etiqueta-resumen admite 2
      // líneas en los seis botones de filtros plegados — a
      // 360 dp con texto 1.3 la cola (rango, actor) se
      // elidía y el botón dejaba de nombrar el estado.
      label: Text(_resumenFiltrosAuditoria(),
          style: AppTexto.metadato,
          maxLines: 2,
          overflow: TextOverflow.ellipsis),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.md, vertical: AppEspacio.sm),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadio.lg),
        ),
      ),
      onPressed: () => _abrirFiltrosAuditoria(esDueno),
      ),
    );
  }

  Future<void> _abrirFiltrosAuditoria(bool esDueno) async {
    final actores = <String>{};
    for (final o in _ops) {
      final a = _usuario(o);
      if (a.isNotEmpty) actores.add(a);
    }
    final r = await showModalBottomSheet<
        ({FiltroAuditoria alcance, bool soloHoy, String? actor})>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(AppRadio.xl)),
      ),
      builder: (ctx) => _HojaFiltrosAuditoria(
        alcance: _filtro,
        soloHoy: _soloHoy,
        actor: _actorFiltro,
        esDueno: esDueno,
        actores: actores.toList()..sort(),
        miActor: _miActor,
      ),
    );
    if (r == null || !mounted) return;
    setState(() {
      _soloHoy = r.soloHoy;
      _actorFiltro = r.actor;
      // Argón Gmail_1-14 #3: «Solo mías» + otro entrenador =
      // lista vacía sin explicación; al filtrar por otro
      // actor el alcance pasa a «Todo». Yunque 2.34 (F-8):
      // la hoja ya resuelve A LA VISTA con esta misma regla
      // (alcanceAlElegirActor); esto queda como segunda
      // puerta, no como corrección silenciosa.
      _filtro = alcanceAlElegirActor(
          alcance: r.alcance, actorElegido: r.actor, miActor: _miActor);
    });
  }

  @override
  Widget build(BuildContext context) {
    final hoy = hoyHabanaIso();
    // Ronda 17 M1-H1: un no-dueño solo ve «Solo mías».
    // (1.36 H-B4 136-1017) manda el _esDueno calculado en
    // la carga, no una re-lectura de sesión en cada build.
    final esDueno = _esDueno;
    // DES-PR-08 (aprobada por Jc 2026-11-21): el conteo
    // de pendientes de sync SALE del resumen — vive solo
    // en el SyncBanner de esta misma pantalla (el hecho
    // se dice una sola vez).

    // v1.6.0: la lista respeta el filtro elegido (por defecto
    // «Otros y alertas»); esto solo filtra la presentación por
    // ACTOR (mías vs. de otro), no por dispositivo. 1.29
    // (FB-16): _ops crece POR BLOQUES con «Ver más antiguas»
    // (ya no hay techo de 100) y la búsqueda mira dentro de
    // lo cargado (detalle con el nombre del cliente y la
    // descripción del tipo).
    final busq = _busqueda.trim().toLowerCase();
    final visibles = _ops
        // A10-02·n: la visibilidad sale de los derivados
        // del bloque (la misma lógica de
        // opVisibleEnAuditoria, calculada una vez); sin
        // derivada (op fuera del río cargado por bloques)
        // se evalúa la función pura de siempre.
        .where((o) {
          final d = _derivadas[o];
          if (d == null) {
            return opVisibleEnAuditoria(o, _filtro,
                miActor: _miActor, miTelegramId: _miTelegramId);
          }
          return switch (_filtro) {
            FiltroAuditoria.todo => true,
            FiltroAuditoria.soloMias => d.miaAuditoria,
            FiltroAuditoria.otrosYAlertas => d.deOtro || d.alerta,
          };
        })
        .where((o) => !_soloHoy || _diaOp(o) == hoy)
        .where((o) => _actorFiltro == null || _usuario(o) == _actorFiltro)
        .where((o) =>
            busq.isEmpty ||
            _detalle(o).toLowerCase().contains(busq) ||
            _descripcionOp('${o['tipo']}').toLowerCase().contains(busq))
        .toList();

    // Agrupar por día manteniendo el orden (ya viene DESC).
    final grupos = <String, List<Map<String, dynamic>>>{};
    for (final op in visibles) {
      final d = _diaOp(op);
      (grupos[d] ??= []).add(op);
    }
    final dias = grupos.keys.toList(); // ya en orden DESC

    return Scaffold(
      appBar: widget.embebida
          ? null
          : appBarIron(
        context,
        'Auditoría',
        acciones: [
          // v1.8.0: vista por persona (turnos, dinero, sensibles).
          IconButton(
            icon: const Icon(Icons.person_search_rounded),
            tooltip: 'Por persona',
            onPressed: () => Navigator.of(context).push(
              RutaIron(
                builder: (_) => const AuditoriaPersonaScreen(),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _cargar,
          ),
        ],
      ),
      body: Column(
        children: [
          const SyncBanner(),
          // Tarjeta resumen.
          if (!_cargando && _ops.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: Tarjeta(
                child: Row(
                  children: [
                    IconoModuloBadge.naranja(Icons.fact_check_rounded),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        // 1.29 (FB-16): contador HONESTO —
                        // «viendo N de M de hoy»: N = las de
                        // hoy ya cargadas, M = las de hoy que
                        // existen. Antes decía «N operaciones
                        // hoy» contando solo las 100 cargadas.
                        // DES-PR-08: solo «Viendo N de M de
                        // hoy» (el conteo honesto FB-16 se
                        // conserva); los pendientes, en el
                        // banner y solo en el banner.
                        // F2F-08 (105-06): el numerador es
                        // lo VISIBLE de hoy (mismo
                        // denominador que las cabeceras de
                        // día), no lo cargado sin filtrar:
                        // con un filtro que deja hoy a cero
                        // ya no se pinta «Viendo N de M» sobre
                        // una lista vacía.
                        'Viendo ${visibles.where((o) => _diaOp(o) == hoy).length} de $_totalHoy de hoy'
                        '${(_filtro != FiltroAuditoria.todo || busq.isNotEmpty || _soloHoy || _actorFiltro != null) ? ' · con filtros' : ''}',
                        style: AppTexto.subtitulo,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          // 1.29 (Oleada 6, FB-16): búsqueda por nombre de
          // cliente o tipo dentro de lo cargado.
          if (!_cargando && _ops.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: TextField(
                controller: _busquedaCtrl,
                decoration: InputDecoration(
                  // F2F-08 (105-12): la búsqueda mira SOLO
                  // lo cargado y el texto humano: el hint lo dice.
                  hintText: 'Buscar en lo cargado (cliente o tipo)…',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _busqueda.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear_rounded),
                          onPressed: () {
                            _busquedaDebounce?.cancel();
                            _busquedaCtrl.clear();
                            setState(() => _busqueda = '');
                          },
                        ),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                // 1.36 H-C3 (136-1023, GF-058): con
                // debounce de 300 ms.
                onChanged: (v) {
                  _busquedaDebounce?.cancel();
                  _busquedaDebounce =
                      Timer(const Duration(milliseconds: 300), () {
                    if (mounted) setState(() => _busqueda = v);
                  });
                },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(child: _botonFiltrosAuditoria(esDueno)),
                ],
              ),
            ),
          // F2F-08 (105-02): si «Ver más» falló HABIENDO filas,
          // el fallo se pinta aquí con su reintento (antes solo
          // vivía en la rama vacía y con filas quedaba un snack
          // transitorio: el registro parecía completo).
          if (!_cargando && _falloCarga != null && _ops.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Tarjeta(
                child: Row(
                  children: [
                    Icon(Icons.error_outline_rounded,
                        color: AppColores.error),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'No se cargaron las más antiguas: $_falloCarga',
                        style: AppTexto.secundario,
                      ),
                    ),
                    TextButton(
                      onPressed: _cargandoMas ? null : _verMas,
                      child: const Text('Reintentar'),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            // 1.29 (Oleada 8, FB-23): con el registro vacío
            // o filtrado a cero, la sección de actividad del
            // servidor va BAJO el estado vacío en un scroll
            // propio (con filas vive como último ítem de la
            // lista del registro: un solo scroll, sin
            // anidados).
            // 1.34 Campo 2 (P-7): el RefrescoIron envuelve
            // TODAS las ramas (vacío incluido): antes solo
            // la lista con filas lo tenía y en los vacíos
            // el gesto moría sin indicador ni recarga.
            child: RefrescoIron(
              onRefresh: _cargar,
              child: _sinFilasVisibles(_cargando, visibles)
                ? SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Sin acotar: el estado vacío se pinta
                        // a su alto natural DENTRO del scroll
                        // (acotarlo en un SizedBox desbordaba
                        // su Column interna).
                        _cuerpoRegistroVacio(),
                        if (esDueno)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                                12, 12, 12, 24),
                            child: SeccionActividadAppClientes(
                              servicio: widget.servicioActividad,
                            ),
                          ),
                      ],
                    ),
                  )
                : _cargando
                // 1.25 T114: esqueleto con la forma de la lista.
                // (Las ramas vacías de esta cadena ya no se
                // alcanzan — las captura _sinFilasVisibles —
                // pero se conservan como red de seguridad.)
                ? const Padding(
                    padding: EdgeInsets.all(AppEspacio.lg),
                    child: SkeletonLista(items: 4))
                : _ops.isEmpty
                    ? EstadoVacio(
                        icono: Icons.fact_check_rounded,
                        titulo: 'Sin operaciones registradas',
                        textoAccion: 'Actualizar',
                        onAccion: _cargar,
                      )
                    : visibles.isEmpty
                        ? EstadoVacio(
                            icono: Icons.filter_alt_off_rounded,
                            titulo: 'Nada con este filtro',
                            // El texto describe el filtro ACTIVO,
                            // no siempre el de por defecto.
                            subtitulo: switch (_filtro) {
                              FiltroAuditoria.otrosYAlertas =>
                                'No hay operaciones de otros ni '
                                    'alertas en el registro reciente.',
                              FiltroAuditoria.soloMias =>
                                'No hay operaciones tuyas en el '
                                    'registro reciente.',
                              FiltroAuditoria.todo =>
                                'No hay operaciones en el registro '
                                    'reciente.',
                            },
                            textoAccion:
                                (_filtro == FiltroAuditoria.todo || !esDueno)
                                    ? null
                                    : 'Ver todo',
                            onAccion: (_filtro == FiltroAuditoria.todo ||
                                    !esDueno)
                                ? null
                                : () => setState(
                                    () => _filtro = FiltroAuditoria.todo),
                          )
                        : ListView.builder(
                          // FB-16: los primeros ítems son los
                          // grupos por día; después, mientras
                          // el río tenga más bloques, el botón
                          // «Ver más antiguas» y, al final de
                          // todo, la sección FB-23 de actividad
                          // del servidor (solo dueño): vive
                          // DENTRO de esta lista para heredar su
                          // único scroll — un scroll exterior
                          // con la lista acotada dentro dejaba
                          // el botón fuera del área desplazable
                          // y los toques caían en la tarjeta.
                          itemCount: dias.length +
                              (_hayMas ? 1 : 0) +
                              (esDueno ? 1 : 0),
                          itemBuilder: (ctx, gi) {
                            if (gi < dias.length) {
                              final dia = dias[gi];
                              final items = grupos[dia]!;
                              return Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  // G-80: cabecera de día de
                                  // la plantilla de Servicios —
                                  // el día a la izquierda y los
                                  // totales del grupo visible a
                                  // la derecha.
                                  Padding(
                                    padding:
                                        const EdgeInsets.fromLTRB(
                                            16, 12, 16, 4),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.baseline,
                                      textBaseline:
                                          TextBaseline.alphabetic,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            _etiquetaDia(dia),
                                            style: AppTexto.subtitulo,
                                          ),
                                        ),
                                        // F2F-08 (105-05): el
                                        // conteo de alertas va en
                                        // color de alerta, no en
                                        // metadato neutro.
                                        Builder(builder: (ctx2) {
                                          final r =
                                              resumenDiaAuditoria(items);
                                          final opsTxt = r.operaciones ==
                                                  1
                                              ? '1 operación'
                                              : '${r.operaciones} operaciones';
                                          return Text.rich(
                                            TextSpan(
                                              style: AppTexto.metadato,
                                              children: [
                                                TextSpan(text: opsTxt),
                                                if (r.alertas > 0)
                                                  TextSpan(
                                                    text: ' · ${r.alertas} '
                                                        'alerta${r.alertas == 1 ? '' : 's'}',
                                                    style: TextStyle(
                                                        color: AppColores
                                                            .alertaTexto(
                                                                ctx2),
                                                        fontWeight:
                                                            FontWeight.w700),
                                                  ),
                                              ],
                                            ),
                                          );
                                        }),
                                      ],
                                    ),
                                  ),
                                  for (final op in items)
                                    _tarjetaOp(ctx, op),
                                ],
                              );
                            }
                            if (_hayMas && gi == dias.length) {
                              return Padding(
                                padding: const EdgeInsets.fromLTRB(
                                    16, 8, 16, 24),
                                child: OutlinedButton.icon(
                                  onPressed:
                                      _cargandoMas ? null : _verMas,
                                  icon: _cargandoMas
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child:
                                              CircularProgressIndicator(
                                                  strokeWidth: 2))
                                      : const Icon(Icons
                                          .expand_more_rounded),
                                  label: const Text('Ver más antiguas'),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize:
                                        const Size.fromHeight(48),
                                  ),
                                ),
                              );
                            }
                            // FB-23: la actividad que la app de
                            // Clientes deja en el SERVIDOR, como
                            // sección propia al final del
                            // registro local. Solo dueño (la
                            // sección misma también se guarda)
                            // y sin bloquear nada del registro:
                            // es otra fuente.
                            return Padding(
                              padding: const EdgeInsets.fromLTRB(
                                  12, 12, 12, 24),
                              child: SeccionActividadAppClientes(
                                servicio: widget.servicioActividad,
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

  /// ¿El registro no tiene filas que listar? (cargando, sin
  /// ops o filtro sin resultados): la rama vacía y la de
  /// filas pintan árboles distintos — esta decide cuál, y
  /// [_cuerpoRegistroVacio] pinta la vacía.
  bool _sinFilasVisibles(
          bool cargando, List<Map<String, dynamic>> visibles) =>
      cargando || _ops.isEmpty || visibles.isEmpty;

  /// El cuerpo del registro cuando no hay filas que listar:
  /// esqueleto cargando, vacío total o vacío por filtro,
  /// con los textos de siempre.
  Widget _cuerpoRegistroVacio() {
    if (_cargando) {
      // 1.25 T114: esqueleto con la forma de la lista.
      return const Padding(
          padding: EdgeInsets.all(AppEspacio.lg),
          child: SkeletonLista(items: 4));
    }
    if (_ops.isEmpty) {
      // 1.36 H-C3 (136-1016, GF-051): si la carga FALLÓ, el
      // vacío es un EstadoError con reintento, no un
      // «sin operaciones» falso.
      if (_falloCarga != null) {
        return EstadoError(
          titulo: 'No se pudo cargar la auditoría',
          detalle: _falloCarga,
          onReintentar: _cargar,
        );
      }
      return EstadoVacio(
        icono: Icons.fact_check_rounded,
        titulo: 'Sin operaciones registradas',
        textoAccion: 'Actualizar',
        onAccion: _cargar,
      );
    }
    final esDueno = _esDueno;
    // 1.36 H-C3 (136-1023, GF-058): con más bloques por
    // cargar, el vacío por filtro también ofrece «Ver más
    // antiguas» (antes solo la rama con filas lo tenía y un
    // filtro sin resultados en el primer bloque era un
    // callejón sin salida).
    if (_hayMas) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          EstadoVacio(
            icono: Icons.filter_alt_off_rounded,
            titulo: 'Nada con este filtro',
            subtitulo: 'Hay operaciones más antiguas por cargar.',
            textoAccion: 'Ver más antiguas',
            onAccion: _verMas,
          ),
        ],
      );
    }
    // F2F-08 (105-11): el vacío nombra TODAS las causas
    // activas (filtro, búsqueda, actor, solo hoy) y la acción
    // las limpia TODAS (antes «Ver todo» solo limpiaba el
    // filtro de actor y el vacío persistía sin explicación).
    final causas = <String>[
      switch (_filtro) {
        FiltroAuditoria.otrosYAlertas => 'operaciones de otros o alertas',
        FiltroAuditoria.soloMias => 'operaciones tuyas',
        FiltroAuditoria.todo => 'operaciones',
      },
      if (_busqueda.trim().isNotEmpty) 'con «${_busqueda.trim()}»',
      if (_actorFiltro != null) 'de $_actorFiltro',
      if (_soloHoy) 'de hoy',
    ];
    final hayCausas = _filtro != FiltroAuditoria.todo ||
        _busqueda.trim().isNotEmpty ||
        _actorFiltro != null ||
        _soloHoy;
    return EstadoVacio(
      icono: Icons.filter_alt_off_rounded,
      titulo: 'Nada con este filtro',
      subtitulo: 'No hay ${causas.join(' ')} en el registro cargado.',
      textoAccion: hayCausas ? 'Ver todo' : null,
      onAccion: !hayCausas
          ? null
          : () => setState(() {
                _filtro = FiltroAuditoria.todo;
                _busqueda = '';
                _busquedaCtrl.clear();
                _actorFiltro = null;
                _soloHoy = false;
              }),
    );
  }

  Widget _tarjetaOp(BuildContext ctx, Map<String, dynamic> op) {
    final tipo = '${op['tipo']}';
    final estado = '${op['estado']}';
    final fecha =
        fechaCorta(op['creada_ts'], 16).replaceAll('T', ' ');
    final detalle = _detalle(op);
    final usuario = _usuario(op);
    final p = _payload(op);
    // A10-02·n: el cliente derivado al anexar el bloque.
    final cid = _derivadas[op]?.clienteId ?? _clienteId(p, tipo);
    final fotoPath = cid != null ? _fotos[cid] : null;
    // (1.36 H-B4 136-1019) existencia precargada en carga.
    final tieneFoto = cid != null && _fotosExisten.contains(cid);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppEspacio.md, vertical: AppEspacio.sm),
      child: Tarjeta(
        padding: EdgeInsets.zero,
        // 1.29 (Oleada 6): Material propio y transparente —
        // el ListTile quedaba bajo el DecoratedBox de la
        // Tarjeta sin un Material intermedio: su tinta no
        // se pintaba y el chequeo del framework lo marca
        // como error.
        child: Material(
          type: MaterialType.transparency,
          child: ListTile(
          // (1.36 H-B4 136-1019) el leading es SIEMPRE el
          // actor (su inicial): la foto del cliente va como
          // chip aparte a la derecha, no le roba el sitio.
          leading: CircleAvatar(
            child: Text(
              usuario.isNotEmpty
                  ? usuario[0].toUpperCase()
                  : '?',
            ),
          ),
          // F2F-08 (105-03): la fila anuncia que se puede
          // tocar y a dónde va: chevron siempre (antes el
          // mismo toque abría ficha o diálogo según un cid
          // invisible, sin señal alguna).
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (tieneFoto)
                Tooltip(
                  message: 'Cliente',
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadio.lg),
                    child: Image.file(
                      File(fotoPath!),
                      width: 32,
                      height: 32,
                      cacheWidth: 96,
                      fit: BoxFit.cover,
                      // Si el archivo desapareció tras la
                      // precarga, el chip se retira solo.
                      errorBuilder: (_, __, ___) =>
                          const SizedBox.shrink(),
                    ),
                  ),
                ),
              Icon(Icons.chevron_right_rounded,
                  size: 18, color: AppColores.textoSecundario(ctx)),
            ],
          ),
          // v1.3.7: título en lenguaje humano, siempre con detalle.
          title: Text(_descripcionOp(tipo), style: AppTexto.subtitulo),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // F2F-08 (105-08): el ESTADO va primero: el
              // título suena completado («Pago anulado») y el
              // estado pendiente/rechazado quedaba en la 3ª
              // línea pequeña, leyéndose al revés.
              Text(
                _etiquetaEstado(estado),
                style: AppTexto.etiqueta.copyWith(
                  color: _colorEstado(estado),
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (detalle.isNotEmpty)
                Text(detalle,
                    style: AppTexto.cuerpo
                        .copyWith(fontWeight: FontWeight.w500)),
              Text('$usuario · $fecha', style: AppTexto.secundario),
            ],
          ),
          // Módulo 6 (1.19): salto al registro. Con cliente
          // identificado (y no protegido) abre su ficha; si no,
          // muestra el detalle completo de la operación.
          onTap: () => _abrirOp(ctx, op, cid),
          ),
        ),
      ),
    );
  }

  void _abrirOp(BuildContext ctx, Map<String, dynamic> op, int? cid) {
    if (cid != null && !_protegidosIds.contains(cid)) {
      Navigator.of(ctx).push(
        RutaIron(builder: (_) => FichaScreen(clienteId: cid)),
      );
      return;
    }
    final tipo = '${op['tipo']}';
    // F3B-50: el detalle abre con la ALERTA (icono+palabra),
    // sigue con la tabla «Antes | Después» solo con los
    // campos cambiados, después el importe (dentro del
    // detalle en lenguaje humano) y cierra con persona,
    // fecha legible y destino.
    final esAlerta = esOpAlerta(op);
    final filasAD = filasAntesDespues(_payload(op));
    showDialog<void>(
      context: ctx,
      builder: (c) => AlertDialog(
        title: Text(_descripcionOp(tipo)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    esAlerta
                        ? Icons.warning_amber_rounded
                        : Icons.info_outline_rounded,
                    size: 18,
                    color: esAlerta
                        ? AppColores.alertaTexto(c)
                        : AppColores.textoSecundario(c),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    esAlerta
                        ? 'Alerta · ${_etiquetaEstado('${op['estado']}')}'
                        : 'Sin alerta · ${_etiquetaEstado('${op['estado']}')}',
                    style: AppTexto.etiqueta.copyWith(
                      fontWeight: FontWeight.bold,
                      color: esAlerta
                          ? AppColores.alertaTexto(c)
                          : AppColores.textoSecundario(c),
                    ),
                  ),
                ],
              ),
              if (filasAD.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text('Cambios', style: AppTexto.etiqueta),
                const SizedBox(height: 6),
                Table(
                  columnWidths: const {
                    0: FlexColumnWidth(1),
                    1: FlexColumnWidth(1.2),
                    2: FlexColumnWidth(1.2),
                  },
                  children: [
                    TableRow(children: [
                      Text('Campo',
                          style: AppTexto.metadato.copyWith(
                              fontWeight: FontWeight.bold)),
                      Text('Antes',
                          style: AppTexto.metadato.copyWith(
                              fontWeight: FontWeight.bold)),
                      Text('Después',
                          style: AppTexto.metadato.copyWith(
                              fontWeight: FontWeight.bold)),
                    ]),
                    for (final f in filasAD)
                      TableRow(children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(f.campo, style: AppTexto.cuerpo),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(f.antes, style: AppTexto.cuerpo),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(f.despues, style: AppTexto.cuerpo),
                        ),
                      ]),
                  ],
                ),
              ],
              if (_detalle(op).isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(_detalle(op)),
              ],
              const SizedBox(height: 12),
              Text('Persona: ${_usuario(op)}'),
              Text('Fecha: ${fechaCorta(op['creada_ts'], 16)}'
                  .replaceAll('T', ' ')),
              Text(cid != null
                  ? 'Destino: la ficha del cliente'
                  : 'Destino: este registro de auditoría'),
              if (cid != null) ...[
                const SizedBox(height: 8),
                const Text('Cliente protegido: su ficha no se abre '
                    'desde aquí.'),
              ],
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }

  String _etiquetaEstado(String estado) =>
      etiquetaEstadoAuditoria(estado);

  Color _colorEstado(String estado) {
    switch (estado) {
      case 'aplicada':
        return AppColores.exito;
      case 'rechazada':
      case 'error':
        return AppColores.error;
      default:
        return AppColores.alerta;
    }
  }
}

/// 1.25 Panel 9: líneas «campo: antes → después» de una op
/// editar_cliente cuyo payload trae la foto 'antes'
/// (capturada al editar con [antesEdicionCliente]). Las ops
/// viejas no la traen: sin líneas, la fila se describe como
/// siempre. Valores vacíos se leen «—»; los largos se
/// recortan (la fila no es sitio para una nota entera).
/// F3B-50: las filas de la tabla «Antes | Después» de una
/// op con foto previa: SOLO los campos que CAMBIARON (antes
/// salían también los presentes en la foto con el mismo
/// valor, que no son un cambio). Cada fila trae la etiqueta
/// legible y ambos valores ya formateados.
List<({String campo, String antes, String despues})> filasAntesDespues(
    Map<String, dynamic> payload) {
  final antes = payload['antes'];
  if (antes is! Map) return const [];
  const etiquetas = {
    'nombre': 'nombre',
    'telefono': 'teléfono',
    'carnet': 'carnet',
    'sexo': 'sexo',
    'notas': 'notas',
    'pagado_hasta': 'vencimiento',
  };
  String fmt(Object? v) {
    final t = '${v ?? ''}'.trim();
    if (t.isEmpty) return '—';
    return t.length > 40 ? '${t.substring(0, 40)}…' : t;
  }

  return [
    for (final e in etiquetas.entries)
      if (antes.containsKey(e.key) &&
          fmt(antes[e.key]) != fmt(payload[e.key]))
        (
          campo: e.value,
          antes: fmt(antes[e.key]),
          despues: fmt(payload[e.key])
        ),
  ];
}

List<String> lineasAntesDespues(Map<String, dynamic> payload) {
  return [
    for (final f in filasAntesDespues(payload))
      '${f.campo}: ${f.antes} → ${f.despues}',
  ];
}

/// v1.3.7: traduce un tipo de op técnico a lenguaje humano.
/// Top-level para poder testearla.
String descripcionOp(String tipo) {
    switch (tipo) {
      case 'inscribir':
        return 'Inscripción de cliente';
      case 'pago_mensual':
        return 'Pago de mensualidad';
      case 'pago_diario':
        return 'Pago diario';
      case 'cambiar_estado':
        return 'Cambio de estado';
      case 'foto':
        return 'Foto de cliente';
      case 'gasto':
        return 'Gasto registrado';
      case 'editar_cliente':
        return 'Edición de cliente';
      case 'editar_pago':
        return 'Edición de pago';
      case 'anular_pago':
        return 'Pago anulado';
      case 'editar_pago_diario':
        return 'Edición de pago diario';
      case 'anular_pago_diario':
        return 'Pago diario anulado';
      case 'eliminar_cliente':
        return 'Cliente eliminado';
      case 'eliminar_foto':
        return 'Foto eliminada';
      case 'admin_usuario':
        return 'Gestión de usuario';
      case 'confirmar_entrega':
        return 'Entrega de efectivo confirmada';
      case 'regalar_mes':
        return 'Mes de cortesía regalado';
      case 'regalar_mes_cumpleanos':
        return 'Mes de cumpleaños regalado';
      case 'apertura_turno':
        return 'Apertura de turno';
      case 'cierre_turno':
        return 'Cierre de turno';
      case 'liquidar_caja':
        return 'Caja liquidada (arqueo)';
      case 'aprobar_incidencia_sync':
        return 'Incidencia de sync aprobada';
      case 'descartar_incidencia_sync':
        return 'Incidencia de sync descartada';
      case 'crear_suplemento':
        return 'Suplemento creado';
      case 'editar_suplemento':
        return 'Suplemento editado';
      case 'eliminar_suplemento':
        return 'Suplemento eliminado';
      case 'venta_suplemento':
        return 'Venta de suplemento';
      case 'anular_venta_suplemento':
        return 'Venta de suplemento anulada';
      case 'foto_suplemento':
        return 'Foto de suplemento';
      case 'inscripcion_venta_suplemento':
        return 'Inscripción + venta de suplemento';
      case 'crear_categoria':
        return 'Categoría creada';
      case 'editar_categoria':
        return 'Categoría editada';
      case 'incidencia':
      case 'crear_incidencia':
        return 'Incidencia reportada';
      case 'editar_incidencia':
        return 'Incidencia editada';
      case 'cambiar_estado_incidencia':
        return 'Estado de incidencia cambiado';
      case 'incidencia_estado':
        return 'Cambio en incidencia';
      case 'agregar_comentario_incidencia':
        return 'Comentario en incidencia';
      case 'registrar_foto_incidencia':
        return 'Foto en incidencia';
      case 'upsert_tipo_incidencia':
        return 'Tipo de incidencia guardado';
      case 'reordenar_tipos_incidencia':
        return 'Tipos de incidencia reordenados';
      case 'guardar_tipos_pago':
        return 'Tipos de pago guardados';
      case 'ajuste':
        return 'Ajuste de configuración';
      case 'auditoria':
        return 'Nota de auditoría';
      default:
        // Yunque 1.36 exhaustivo (EE-8): un tipo sin caso no
        // se pinta como código «desguionado» — la etiqueta
        // genérica del catálogo central (tipos_operacion).
        return 'Operación sin etiquetar';
    }
}

/// 1.34 (C-48 · G-01): hoja de filtros de la Auditoría.
/// Trabaja sobre una copia temporal: nada se aplica hasta
/// tocar «Aplicar» (que devuelve el trío por el Navigator);
/// «Limpiar» devuelve la copia a los valores por defecto.
class _HojaFiltrosAuditoria extends StatefulWidget {
  final FiltroAuditoria alcance;
  final bool soloHoy;
  final String? actor;
  final bool esDueno;
  final List<String> actores;
  final String? miActor;

  const _HojaFiltrosAuditoria({
    required this.alcance,
    required this.soloHoy,
    required this.actor,
    required this.esDueno,
    required this.actores,
    required this.miActor,
  });

  @override
  State<_HojaFiltrosAuditoria> createState() =>
      _HojaFiltrosAuditoriaState();
}

class _HojaFiltrosAuditoriaState extends State<_HojaFiltrosAuditoria> {
  late FiltroAuditoria _alcance = widget.alcance;
  late bool _soloHoy = widget.soloHoy;
  late String? _actor = widget.actor;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
            AppEspacio.lg, AppEspacio.md, AppEspacio.lg, AppEspacio.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text('Filtros', style: AppTexto.subtitulo),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Cerrar',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.sm),
            const Text('Alcance', style: AppTexto.etiqueta),
            RadioGroup<FiltroAuditoria>(
              groupValue: _alcance,
              // Yunque 3 (K3-3): la regla de F-8 también al
              // revés — si con un actor ajeno elegido se toca
              // el radio «Solo mías», el actor se limpia A LA
              // VISTA (el chip «Todos» se marca en el acto);
              // antes la contradicción quedaba visible y el
              // padre la corregía en silencio al Aplicar.
              onChanged: (v) => setState(() {
                if (v == null) return;
                final r = alcanceAlElegirAlcance(
                    nuevoAlcance: v,
                    actorElegido: _actor,
                    miActor: widget.miActor);
                _alcance = r.alcance;
                _actor = r.actor;
              }),
              child: Column(
                children: [
                  if (widget.esDueno) ...[
                    const RadioListTile<FiltroAuditoria>(
                      value: FiltroAuditoria.otrosYAlertas,
                      title: Text('Otros y alertas'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                    const RadioListTile<FiltroAuditoria>(
                      value: FiltroAuditoria.todo,
                      title: Text('Todo'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ],
                  const RadioListTile<FiltroAuditoria>(
                    value: FiltroAuditoria.soloMias,
                    title: Text('Solo mías'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppEspacio.md),
            const Text('Recorte', style: AppTexto.etiqueta),
            SwitchListTile(
              value: _soloHoy,
              onChanged: (v) => setState(() => _soloHoy = v),
              title: const Text('Solo hoy'),
              dense: true,
              contentPadding: EdgeInsets.zero,
            ),
            if (widget.esDueno && widget.actores.isNotEmpty) ...[
              const SizedBox(height: AppEspacio.sm),
              const Text('Entrenador', style: AppTexto.etiqueta),
              const SizedBox(height: AppEspacio.sm),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Todos'),
                    selected: _actor == null,
                    onSelected: (_) => setState(() => _actor = null),
                  ),
                  for (final a in widget.actores)
                    ChoiceChip(
                      label: Text(a),
                      selected: _actor == a,
                      // Yunque 2.34 (F-8): al elegir un actor
                      // ajeno con «Solo mías» puesto, el
                      // alcance pasa a «Todo» A LA VISTA (el
                      // radio se mueve en el acto): antes la
                      // hoja devolvía la combinación imposible
                      // y el padre la corregía en silencio al
                      // aplicar.
                      onSelected: (_) => setState(() {
                        _actor = a;
                        _alcance = alcanceAlElegirActor(
                            alcance: _alcance,
                            actorElegido: a,
                            miActor: widget.miActor);
                      }),
                    ),
                ],
              ),
            ],
            const SizedBox(height: AppEspacio.lg),
            Row(
              children: [
                TextButton(
                  onPressed: () => setState(() {
                    _alcance = widget.esDueno
                        ? FiltroAuditoria.otrosYAlertas
                        : FiltroAuditoria.soloMias;
                    _soloHoy = false;
                    _actor = null;
                  }),
                  child: const Text('Limpiar'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop((
                    alcance: _alcance,
                    soloHoy: _soloHoy,
                    actor: _actor,
                  )),
                  child: const Text('Aplicar'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Yunque 2.34 (F-7): resumen del botón de filtros de
/// Auditoría con gramática corta — el actor entra por su
/// primera palabra (un nombre completo se comía la cola a
/// 360 dp × 1.3 y el resumen dejaba de nombrar el estado).
/// PURO.
String resumenFiltrosAuditoriaTxt({
  required String alcance,
  required bool soloHoy,
  required String? actor,
}) {
  // Yunque 3 (K3-5): con actor en el resumen, «Otros y
  // alertas» se acorta a «Otros» — con la categoría larga el
  // actor caía a una 3ª línea y se elidía. Sin actor, la
  // categoría va entera.
  final alcanceTxt =
      (actor != null && alcance == 'Otros y alertas') ? 'Otros' : alcance;
  final partes = <String>['Filtrar', alcanceTxt];
  if (soloHoy) partes.add('Hoy');
  if (actor != null) {
    // Yunque 3 (K3-6): los actores sintéticos de actorDeOp
    // («Este dispositivo» / «Otro usuario») van ENTEROS —
    // su primera palabra («Este» / «Otro») se lee como el
    // nombre de una persona y no nombra el estado real.
    // Yunque 4 (L3-3): con «Hoy» además, el sintético
    // entero no cabe a escala 1,3 en las 2 líneas del botón
    // (medido: 251/227 px contra 232 de presupuesto) y el
    // ellipsis se comía justo la palabra salvada por K3-6;
    // solo en esa combinación el sintético se abrevia —
    // sin «Hoy» sigue entero.
    final sintetico =
        actor == 'Este dispositivo' || actor == 'Otro usuario';
    if (sintetico && soloHoy) {
      partes.add(
          actor == 'Este dispositivo' ? 'Este disp.' : 'Otro usu.');
    } else {
      partes.add(sintetico ? actor : primeraPalabraResumen(actor));
    }
  }
  return partes.join(' · ');
}

/// Yunque 2.34 (F-8): la regla «Solo mías» + actor ajeno =
/// «Todo», en UN solo sitio. La usan la hoja de filtros (a
/// la vista, al tocar el chip del actor) y la pantalla (como
/// segunda puerta al aplicar). PURO.
FiltroAuditoria alcanceAlElegirActor({
  required FiltroAuditoria alcance,
  required String? actorElegido,
  required String? miActor,
}) {
  // 1.36 H-C3 (136-1020, GF-055): la comparación va
  // NORMALIZADA con normalizarActor, igual que esOpMia
  // (antes «Duany» vs «duany » se trataban como actores
  // distintos y el alcance saltaba a Todo sin serlo).
  if (actorElegido != null &&
      actorElegido.isNotEmpty &&
      (miActor == null ||
          normalizarActor(actorElegido) != normalizarActor(miActor)) &&
      alcance == FiltroAuditoria.soloMias) {
    return FiltroAuditoria.todo;
  }
  return alcance;
}

/// Yunque 3 (K3-3): la dirección inversa de
/// [alcanceAlElegirActor] — al elegir el ALCANCE por el
/// radio, si el nuevo alcance es «Solo mías» y hay un actor
/// AJENO elegido, el actor se limpia (null = chip «Todos»);
/// con el actor propio o sin actor, la elección se respeta
/// tal cual. PURO.
({FiltroAuditoria alcance, String? actor}) alcanceAlElegirAlcance({
  required FiltroAuditoria nuevoAlcance,
  required String? actorElegido,
  required String? miActor,
}) {
  // 1.36 H-C3 (136-1020, GF-055): comparación normalizada.
  if (nuevoAlcance == FiltroAuditoria.soloMias &&
      actorElegido != null &&
      actorElegido.isNotEmpty &&
      (miActor == null ||
          normalizarActor(actorElegido) != normalizarActor(miActor))) {
    return (alcance: nuevoAlcance, actor: null);
  }
  return (alcance: nuevoAlcance, actor: actorElegido);
}
