// lib/ui/editor_plan_nutricional.dart
// v1.3.9 Sprint 2 (#4): editor de plan nutricional.
// Jc escribe sus propios planes; el editor es texto libre con
// plantillas personales guardadas en SharedPreferences.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_bar.dart';
import 'diseno.dart';
import 'componentes.dart';
import 'vista_plan_cliente.dart';
import '../app_log.dart';
import '../auth.dart';
import '../permisos_entrenador.dart';
import '../planes_procedencia.dart';
import '../planes_solicitudes.dart';

/// Plan del invitado — contenido desde el `detalle` (jsonb) de
/// `sync_planes_invitados`: espeja las dos formas que el editor
/// de clientes ya tolera al cargar (Map con `contenido`, o el
/// propio string Markdown).
String contenidoDesdeDetallePlan(dynamic detalle) {
  if (detalle is Map) return '${detalle['contenido'] ?? ''}';
  if (detalle is String) return detalle;
  return '';
}

/// 20×20 T3 · S03-231: ¿el detalle de un plan EXISTENTE
/// es legible? (Map con `contenido` String, o el propio
/// String). Si no, la interpretación es FALLO de carga:
/// un detalle ausente/null/no-String producía un
/// ConPlan con contenido '' EDITABLE y al guardar se
/// pisaba el plan real, saltando la guarda
/// anti-sobreescritura.
bool detallePlanLegible(dynamic detalle) =>
    (detalle is Map && detalle['contenido'] is String) ||
    detalle is String;

/// A3 (Hydrogen adjudicado, 2026-12-01): destino del plan con
/// TIPO SELLADO — cliente o invitado, sin flags sueltos: es
/// imposible construir un guardado de invitado contra la tabla
/// de clientes o al revés, porque cada subtipo lleva SU id y
/// cada vía lee su propio tipo.
sealed class PlanDestino {
  const PlanDestino();
}

final class PlanDestinoCliente extends PlanDestino {
  final String clienteId;
  const PlanDestinoCliente(this.clienteId);
}

/// 1.44 (PLAN-MACROS, adenda mini ficha): los 4 macros
/// ESTRUCTURADOS del plan — kcal y gramos de proteína,
/// carbohidratos y grasas. Viven en columnas propias del
/// servidor (sync_planes_nutricionales /
/// sync_planes_invitados) y viajan como parámetros
/// opcionales de las RPC de guardado: parámetro ausente
/// (null) = el servidor CONSERVA el valor guardado, así
/// una app vieja que guarda el plan nunca los borra. La
/// app de Clientes los pinta en la mini ficha del Inicio;
/// NUNCA se sacan parseando el texto del plan.
class MacrosPlan {
  final int? kcal;
  final int? proteinaG;
  final int? carbosG;
  final int? grasasG;
  const MacrosPlan(
      {this.kcal, this.proteinaG, this.carbosG, this.grasasG});

  factory MacrosPlan.desdeMapa(Map<String, dynamic> m) => MacrosPlan(
        kcal: (m['kcal'] as num?)?.toInt(),
        proteinaG: (m['proteina_g'] as num?)?.toInt(),
        carbosG: (m['carbos_g'] as num?)?.toInt(),
        grasasG: (m['grasas_g'] as num?)?.toInt(),
      );

  bool get vacio =>
      kcal == null && proteinaG == null && carbosG == null && grasasG == null;

  Map<String, dynamic> aParams() => {
        'p_kcal': kcal,
        'p_proteina_g': proteinaG,
        'p_carbohidratos_g': carbosG,
        'p_grasas_g': grasasG,
      };

  @override
  bool operator ==(Object other) =>
      other is MacrosPlan &&
      other.kcal == kcal &&
      other.proteinaG == proteinaG &&
      other.carbosG == carbosG &&
      other.grasasG == grasasG;

  @override
  int get hashCode => Object.hash(kcal, proteinaG, carbosG, grasasG);
}

/// Un campo de macro tecleado: vacío → null (sin dato);
/// entero válido → el valor; cualquier otra cosa
/// → FormatException con el nombre del campo, para que el
/// guardado avise en llano en vez de mandar basura.
/// 20×20 T3 · S03-233: el 0 NO es un dato real (un macro
/// en 0 se descarta como el vacío, avisando) y el tope
/// no es el mismo para kcal que para gramos: 20000 kcal
/// es un plan extremo pero posible; 20000 g de proteína
/// no lo es — gramos topan a 2000.
int? parsearMacro(String texto, String campo) {
  final t = texto.trim();
  if (t.isEmpty) return null;
  final v = int.tryParse(t);
  final tope = campo == 'kcal' ? 20000 : 2000;
  if (v == null || v <= 0 || v > tope) {
    throw FormatException('El campo $campo debe ser un número entero '
        'entre 1 y $tope');
  }
  return v;
}

final class PlanDestinoInvitado extends PlanDestino {
  final String invitadoId;
  const PlanDestinoInvitado(this.invitadoId);
}

/// Plan del invitado — parámetros EXACTOS de la RPC gemela
/// `guardar_plan_invitado` (contrato vivo del servidor): el
/// detalle es el jsonb objeto con el Markdown en `contenido`
/// — el formato EXACTO con el que el servidor guarda el plan
/// del cliente en sync_planes_nutricionales (la batería del
/// carril de servidor lo probó así: detalle:{contenido:…}) y
/// el que la validación A4 de la RPC exige (clave `contenido`
/// string no vacía, ≤30000). El objetivo es obligatorio en el
/// servidor (vacío → la RPC rebota): la UI lo valida antes.
Map<String, dynamic> paramsGuardarPlanInvitado({
  required String invitadoId,
  required String objetivo,
  required String contenido,
  MacrosPlan macros = const MacrosPlan(),
  // 1.46 · G146-01 (S-02): la vía EXPLÍCITA de limpieza
  // — con true, el servidor ASIGNA los macros tal como
  // llegan (null = vacío de verdad); sin él conserva
  // como hasta la 1.45 (ver MacrosPlan).
  bool limpiarMacros = false,
}) =>
    {
      'p_invitado_id': invitadoId,
      'p_objetivo': objetivo.trim(),
      'p_detalle': {'contenido': contenido},
      // PLAN-MACROS: null = conservar (ver MacrosPlan).
      ...macros.aParams(),
      'p_limpiar_macros': limpiarMacros,
    };

/// 1.43 · PLAN-CIERRE: orquestación del guardado según el
/// destino sellado, extraída del widget para poder probarla
/// sin Supabase ni pantalla.
/// - Invitado: SOLO su guardado — `guardar_plan_invitado`
///   ya marca su solicitud atendida en el servidor; la
///   marca nueva NO se llama en esta vía.
/// - Cliente: guardado y, SOLO si este tuvo éxito, la marca
///   de atendida(s) de ese cliente. La marca es BEST-EFFORT
///   en dos capas: el servicio ya traga su fallo, y si aun
///   así [marcarAtendidaCliente] lanzara, aquí se registra
///   en AppLog (o en [registrarFalloMarca]) y el guardado
///   se da por bueno — nunca se deshace ni se convierte en
///   error visible.
/// - Si el guardado (de cualquiera de las dos vías) falla,
///   el error SÍ se propaga y la marca ni se intenta.
Future<void> ejecutarGuardadoPlan({
  required PlanDestino destino,
  required Future<void> Function(String clienteId) guardarCliente,
  required Future<void> Function(String invitadoId) guardarInvitado,
  required Future<void> Function(String clienteId)
      marcarAtendidaCliente,
  void Function(Object error)? registrarFalloMarca,
}) async {
  switch (destino) {
    case PlanDestinoInvitado(:final invitadoId):
      await guardarInvitado(invitadoId);
    case PlanDestinoCliente(:final clienteId):
      await guardarCliente(clienteId);
      try {
        await marcarAtendidaCliente(clienteId);
      } catch (e) {
        if (registrarFalloMarca != null) {
          registrarFalloMarca(e);
        } else {
          AppLog.error('plan_nutricional', 'marcar_atendida_fallo',
              d: '$e');
        }
      }
  }
}

/// A3: interpretación sellada de la respuesta de
/// `obtener_plan_invitado` ({existe, objetivo, detalle,
/// actualizado_en, creado_por}):
/// - nulo o forma inesperada → FALLO de carga (el editor se
///   bloquea y ofrece reintentar; NUNCA formulario vacío
///   editable, que al guardar pisaría el plan real);
/// - existe=false → sin plan todavía (editor vacío editable);
/// - existe=true → el plan guardado, para editarlo.
sealed class CargaPlanInvitado {
  const CargaPlanInvitado();
}

final class CargaPlanInvitadoFallo extends CargaPlanInvitado {
  const CargaPlanInvitadoFallo();
}

final class CargaPlanInvitadoSinPlan extends CargaPlanInvitado {
  const CargaPlanInvitadoSinPlan();
}

final class CargaPlanInvitadoConPlan extends CargaPlanInvitado {
  final String objetivo;
  final String contenido;
  final String? creadoPor;
  final DateTime? actualizadoEn;
  final MacrosPlan macros;
  const CargaPlanInvitadoConPlan({
    required this.objetivo,
    required this.contenido,
    this.creadoPor,
    this.actualizadoEn,
    this.macros = const MacrosPlan(),
  });
}

CargaPlanInvitado interpretarObtenerPlanInvitado(dynamic res) {
  dynamic data = res;
  if (data is List) {
    if (data.isEmpty) return const CargaPlanInvitadoFallo();
    data = data.first;
  }
  if (data is! Map) return const CargaPlanInvitadoFallo();
  final m = Map<String, dynamic>.from(data);
  if (!m.containsKey('existe')) return const CargaPlanInvitadoFallo();
  if (m['existe'] != true) return const CargaPlanInvitadoSinPlan();
  // S03-231: existe pero el detalle no es legible ⇒
  // FALLO, nunca un ConPlan vacío editable.
  if (!detallePlanLegible(m['detalle'])) {
    return const CargaPlanInvitadoFallo();
  }
  final ae = m['actualizado_en'];
  return CargaPlanInvitadoConPlan(
    objetivo: '${m['objetivo'] ?? ''}',
    contenido: contenidoDesdeDetallePlan(m['detalle']),
    creadoPor: m['creado_por']?.toString(),
    actualizadoEn: ae != null ? DateTime.tryParse('$ae') : null,
    macros: MacrosPlan.desdeMapa(m),
  );
}

/// 1.44 · GES-PLAN-PRIMERO: interpretación sellada de la
/// respuesta de `obtener_plan_cliente`. Esa RPC es RETURNS
/// TABLE: para un cliente SIN plan activo devuelve CERO
/// filas y PostgREST entrega una lista VACÍA — eso es una
/// consulta EXITOSA sin plan, no un fallo. Antes, la lista
/// vacía no era Map y caía en la guarda R3-M6-5 como fallo
/// de carga: era imposible crear el primer plan de un
/// cliente desde el editor (caso de campo: Yosiel López,
/// 234, sin fila en sync_planes_nutricionales).
/// - lista vacía → SIN PLAN (editor en blanco, modo
///   creación);
/// - respuesta nula o payload que no sea Map en una lista
///   no vacía → FALLO (la guarda anti-sobreescritura del
///   Yunque queda intacta: con plan, el fetch devuelve su
///   fila o lanza; nunca devuelve cero filas);
/// - fila (o Map suelto tolerado) → el plan guardado.
sealed class CargaPlanCliente {
  const CargaPlanCliente();
}

final class CargaPlanClienteFallo extends CargaPlanCliente {
  const CargaPlanClienteFallo();
}

final class CargaPlanClienteSinPlan extends CargaPlanCliente {
  const CargaPlanClienteSinPlan();
}

final class CargaPlanClienteConPlan extends CargaPlanCliente {
  final String contenido;
  final String? actualizadoPor;
  final String? creadoPor;
  final DateTime? actualizadoEn;
  final MacrosPlan macros;

  /// 1.46 · G146-02 (S-06): el objetivo del plan VIVO —
  /// obtener_plan_cliente ya lo devolvía y el editor lo
  /// tiraba (por eso el objetivo «no se guardaba» en la
  /// vía de cliente).
  final String objetivo;
  const CargaPlanClienteConPlan({
    required this.contenido,
    this.actualizadoPor,
    this.creadoPor,
    this.actualizadoEn,
    this.macros = const MacrosPlan(),
    this.objetivo = '',
  });
}

CargaPlanCliente interpretarObtenerPlanCliente(dynamic res) {
  if (res == null) return const CargaPlanClienteFallo();
  dynamic data = res;
  if (data is List) {
    // GES-PLAN-PRIMERO: cero filas de la función tabla =
    // el cliente aún no tiene plan. NO es un fallo.
    if (data.isEmpty) return const CargaPlanClienteSinPlan();
    data = data.first;
  }
  if (data is! Map) return const CargaPlanClienteFallo();
  final m = Map<String, dynamic>.from(data);
  // S03-231: hay fila (hay plan) pero el detalle no es
  // legible ⇒ FALLO, nunca un ConPlan vacío editable.
  if (!detallePlanLegible(m['detalle'])) {
    return const CargaPlanClienteFallo();
  }
  final ae = m['actualizado_en'];
  return CargaPlanClienteConPlan(
    contenido: contenidoDesdeDetallePlan(m['detalle']),
    actualizadoPor: m['actualizado_por']?.toString(),
    creadoPor: m['creado_por']?.toString(),
    actualizadoEn: ae != null ? DateTime.tryParse('$ae') : null,
    macros: MacrosPlan.desdeMapa(m),
    objetivo: '${m['objetivo'] ?? ''}',
  );
}

/// A10-27·k (1.50, PURO): la decisión de salida frente a la
/// IA del plan — se confirma SOLO cuando ya existe texto de
/// IA generado y aún no guardado/aplicado (o su cierre quedó
/// pendiente): perderlo sí es una pérdida. Si la IA solo
/// está EN VUELO (petición sin resultado), la salida es
/// libre: se abandona la petición y no hay diálogo.
bool debeConfirmarSalidaPorIa({
  required bool textoIaGeneradoSinAplicar,
  required bool cierreIaPendiente,
}) =>
    textoIaGeneradoSinAplicar || cierreIaPendiente;

class EditorPlanNutricional extends StatefulWidget {
  final PlanDestino destino;
  final String nombreCliente;

  /// A3: en modo invitado, true si ese invitado YA se
  /// convirtió en cliente: el modo queda bloqueado (su plan
  /// pasa a ser el de cliente, en sync_planes_nutricionales).
  final bool invitadoConvertido;

  /// 1.45 · IA-PLAN-145: la solicitud de plan desde la
  /// que se abrió el editor (solo la pasa la bandeja
  /// «Planes pedidos»). Con ella, el editor puede entrar
  /// en modo borrador si la IA ya dejó uno `listo`. Sin
  /// ella (aperturas desde la ficha), el editor es el de
  /// siempre, sin tocar.
  final int? solicitudId;

  /// El objetivo tal como lo pidió la solicitud (vía
  /// invitado: precarga del campo si el plan aún no
  /// tiene objetivo propio).
  final String? objetivoSolicitud;

  // No const: el destino sellado se construye con el id que
  // llega por parámetro (no es un valor constante).
  EditorPlanNutricional({
    super.key,
    required String clienteId,
    required this.nombreCliente,
    this.solicitudId,
    this.objetivoSolicitud,
  })  : destino = PlanDestinoCliente(clienteId),
        invitadoConvertido = false;

  /// Vía del invitado: el MISMO editor, con el invitado como
  /// destinatario (lee con `obtener_plan_invitado` y guarda
  /// con `guardar_plan_invitado`).
  EditorPlanNutricional.invitado({
    super.key,
    required String invitadoId,
    required String nombreInvitado,
    this.invitadoConvertido = false,
    this.solicitudId,
    this.objetivoSolicitud,
  })  : destino = PlanDestinoInvitado(invitadoId),
        nombreCliente = nombreInvitado;

  bool get esInvitado => destino is PlanDestinoInvitado;

  @override
  State<EditorPlanNutricional> createState() =>
      _EditorPlanNutricionalState();
}

/// A10-15·k: la resolución del objetivo al cargar, en un
/// solo sitio (antes copiada en las cuatro ramas de
/// _cargar: sin/con plan × invitado/cliente). Regla
/// G146-02 (S-06): sin plan, la solicitud precarga el campo
/// y la base queda vacía; con plan, la base es el objetivo
/// guardado y la solicitud MANDA sobre él si difiere.
/// Devuelve (campo a pintar, base cargada, vino de la
/// solicitud).
({String campo, String base, bool desdeSolicitud}) resolverObjetivoCarga({
  required String objetivoPlan,
  required String? objetivoSolicitud,
}) {
  final objSol = objetivoSolicitud?.trim() ?? '';
  final desde = objSol.isNotEmpty && objSol != objetivoPlan;
  return (
    campo: desde ? objSol : objetivoPlan,
    base: objetivoPlan,
    desdeSolicitud: desde,
  );
}

class _EditorPlanNutricionalState
    extends State<EditorPlanNutricional> {
  final _ctrl = TextEditingController();
  // Solo vía invitado: el objetivo del plan (columna `objetivo`
  // de sync_planes_invitados / p_objetivo de la RPC gemela).
  final _ctrlObjetivo = TextEditingController();
  String _objetivoCargado = '';
  // PLAN-MACROS: los 4 campos numéricos y su base cargada
  // (para detectar cambios sin guardar).
  final _ctrlKcal = TextEditingController();
  final _ctrlProteina = TextEditingController();
  final _ctrlCarbos = TextEditingController();
  final _ctrlGrasas = TextEditingController();
  MacrosPlan _macrosCargados = const MacrosPlan();

  String _textoMacro(int? v) => v == null ? '' : '$v';

  void _pintarMacros(MacrosPlan m) {
    _ctrlKcal.text = _textoMacro(m.kcal);
    _ctrlProteina.text = _textoMacro(m.proteinaG);
    _ctrlCarbos.text = _textoMacro(m.carbosG);
    _ctrlGrasas.text = _textoMacro(m.grasasG);
    _macrosCargados = m;
  }

  /// Los macros tecleados, o null si alguno no es un
  /// entero válido (el guardado avisa con el detalle).
  MacrosPlan? _macrosTecleados() {
    try {
      return MacrosPlan(
        kcal: parsearMacro(_ctrlKcal.text, 'kcal'),
        proteinaG: parsearMacro(_ctrlProteina.text, 'proteína'),
        carbosG: parsearMacro(_ctrlCarbos.text, 'carbohidratos'),
        grasasG: parsearMacro(_ctrlGrasas.text, 'grasas'),
      );
    } on FormatException {
      return null;
    }
  }

  /// A10-28·k (SOL): el aviso del PRIMER macro inválido,
  /// con su campo nombrado (parsearMacro ya lo trae en su
  /// FormatException) — o null si los cuatro tecleados son
  /// válidos. Lo usan el guardado y la vista previa: antes
  /// el guardado daba un error genérico con los 4 campos y
  /// la previa enseñaba los macros CARGADOS como actuales.
  String? _errorMacroTecleado() {
    for (final (ctrl, campo) in [
      (_ctrlKcal, 'kcal'),
      (_ctrlProteina, 'proteína'),
      (_ctrlCarbos, 'carbohidratos'),
      (_ctrlGrasas, 'grasas'),
    ]) {
      try {
        parsearMacro(ctrl.text, campo);
      } on FormatException catch (e) {
        return e.message;
      }
    }
    return null;
  }
  bool _cargando = true;
  bool _guardando = false;
  // 1.45 · IA-PLAN-145: el modo borrador (solo si
  // plan_ia_obtener devolvió un borrador `listo` con
  // contenido y la carga del plan real no falló) y el
  // interruptor del aviso de WhatsApp al aprobar.
  bool _modoBorrador = false;
  bool _avisoWaBorrador = false;

  // P-GES-70: las tres líneas de procedencia del borrador
  // (texto / macros / objetivo) calculadas al activarlo, y
  // la marca de que el texto ya viene de la plantilla
  // personal (apaga la etiqueta «Borrador hecho por IA»).
  List<String> _procBorrador = const [];
  bool _textoDePlantilla = false;

  // 1.46 · G146-02 (S-06): el objetivo pintado vino de
  // la SOLICITUD (manda sobre el guardado): la nota
  // visual lo declara para que no pase por un cambio
  // silencioso.
  bool _objetivoDesdeSolicitud = false;

  // 1.46 · G146-05 (S-08): la lectura del borrador
  // falló de verdad (red/RPC) — distinto de «no hay
  // borrador»: se enseña con su reintento.
  bool _falloLecturaBorrador = false;

  // 1.46 · G146-03 (S-03): el plan se guardó pero el
  // cierre del borrador de IA falló — el editor se
  // queda con el cierre pendiente a la vista.
  bool _cierreIaPendiente = false;
  // Yunque R3-M6-5: la carga del plan falló (o devolvió una
  // forma inesperada): el editor queda NO editable y sin
  // guardar hasta que una recarga traiga el plan real. Sin
  // esta marca, un fallo dejaba el editor vacío, editable y
  // guardable, y teclear encima sobrescribía a ciegas el
  // plan que el servidor sí tenía.
  bool _falloCarga = false;
  // 1.36 H-C2 (136-960): el contenido tal como cargó —
  // salir con el texto cambiado pide confirmación.
  String _contenidoCargado = '';
  bool get _hayCambios =>
      !_cargando &&
      !_falloCarga &&
      (_ctrl.text != _contenidoCargado ||
          // 1.46 · G146-02: el objetivo cuenta como
          // cambio en AMBAS vías (antes solo invitado:
          // en cliente ni se pintaba ni se guardaba).
          _ctrlObjetivo.text != _objetivoCargado ||
          _macrosTecleados() != _macrosCargados);
  String? _actualizadoPor;
  String? _creadoPor;
  DateTime? _actualizadoEn;

  // 136-960: el PopScope se reconstruye cuando el
  // estado «hay cambios» VOLTEA (escribir no llama a
  // setState por sí solo).
  bool _cambiosPrev = false;
  void _alCambiarTexto() {
    final h = _hayCambios;
    if (h != _cambiosPrev) {
      _cambiosPrev = h;
      if (mounted) setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_alCambiarTexto);
    _ctrlObjetivo.addListener(_alCambiarTexto);
    for (final c in [_ctrlKcal, _ctrlProteina, _ctrlCarbos, _ctrlGrasas]) {
      c.addListener(_alCambiarTexto);
    }
    _cargar();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _ctrlObjetivo.dispose();
    _ctrlKcal.dispose();
    _ctrlProteina.dispose();
    _ctrlCarbos.dispose();
    _ctrlGrasas.dispose();
    super.dispose();
  }

  /// A3: modo invitado bloqueado si ya se convirtió en
  /// cliente (su plan vive ya en la ficha de cliente).
  bool get _bloqueadoConvertido =>
      widget.esInvitado && widget.invitadoConvertido;

  String get _clienteId =>
      (widget.destino as PlanDestinoCliente).clienteId;
  String get _invitadoId =>
      (widget.destino as PlanDestinoInvitado).invitadoId;

  /// A10-25·k: vuelo real de carga en curso (distinto de
  /// _cargando, que NACE en true para pintar el spinner
  /// inicial: guardarse en él bloquearía la primera
  /// carga).
  bool _cargaEnVuelo = false;

  Future<void> _cargar() async {
    // A10-25·k: guarda SÍNCRONA de reentrada — una
    // segunda llamada con la carga en vuelo sale al
    // instante, sin duplicar la RPC ni la lectura del
    // borrador.
    if (_cargaEnVuelo) return;
    _cargaEnVuelo = true;
    try {
      await _cargarReal();
    } finally {
      _cargaEnVuelo = false;
    }
  }

  Future<void> _cargarReal() async {
    if (_bloqueadoConvertido) {
      setState(() => _cargando = false);
      return;
    }
    setState(() {
      _cargando = true;
      _falloCarga = false;
    });
    // A10-07·k: la lectura del borrador IA arranca YA, en
    // paralelo a la RPC del plan, envuelta en un futuro que
    // captura (valor, error) sin lanzar; se recoge solo
    // tras interpretar el plan y se descarta si este falló
    // (las puertas de _activarBorradorSiListo no cambian).
    final futuroBorrador = _leerBorradorCapturado();
    try {
      if (widget.esInvitado) {
        // A3: la carga va por la RPC de staff
        // `obtener_plan_invitado` (la despliega el carril de
        // servidor; aquí solo se consume). Su contrato
        // distingue «sin plan» (existe=false) de FALLO
        // (respuesta nula o forma inesperada): el fallo
        // bloquea la edición igual que en la vía cliente —
        // nunca un formulario vacío guardable encima del
        // plan real.
        final res = await Supabase.instance.client
            .rpc('obtener_plan_invitado',
                params: {'p_invitado_id': _invitadoId})
            .timeout(const Duration(seconds: 12));
        if (!mounted) return;
        switch (interpretarObtenerPlanInvitado(res)) {
          case CargaPlanInvitadoFallo():
            setState(() {
              _falloCarga = true;
              _cargando = false;
            });
          case CargaPlanInvitadoSinPlan():
            setState(() {
              _ctrl.text = '';
              _contenidoCargado = '';
              // A10-15·k: resolución del objetivo compartida.
              final objRes = resolverObjetivoCarga(
                  objetivoPlan: '',
                  objetivoSolicitud: widget.objetivoSolicitud);
              _ctrlObjetivo.text = objRes.campo;
              _objetivoCargado = objRes.base;
              if (objRes.desdeSolicitud) {
                _objetivoDesdeSolicitud = true;
              }
              _pintarMacros(const MacrosPlan());
            });
          case CargaPlanInvitadoConPlan(
              :final objetivo,
              :final contenido,
              :final creadoPor,
              :final actualizadoEn,
              :final macros
            ):
            setState(() {
              _ctrl.text = contenido;
              _contenidoCargado = contenido;
              // A10-15·k: resolución del objetivo compartida
              // (G146-02: en un ajuste, la solicitud manda).
              final objRes = resolverObjetivoCarga(
                  objetivoPlan: objetivo,
                  objetivoSolicitud: widget.objetivoSolicitud);
              _ctrlObjetivo.text = objRes.campo;
              _objetivoCargado = objRes.base;
              if (objRes.desdeSolicitud) {
                _objetivoDesdeSolicitud = true;
              }
              _pintarMacros(macros);
              _creadoPor = creadoPor;
              _actualizadoEn = actualizadoEn;
            });
        }
        await _activarBorradorSiListo(preleido: futuroBorrador);
        if (!mounted) return;
        // 1.46 · G146-05 (S-08): la carga solo termina
        // DESPUÉS de leer el borrador — antes el editor
        // se abría editable mientras esa lectura seguía
        // en vuelo.
        setState(() => _cargando = false);
        return;
      }
      // Autoauditoría 1.22 #2: la LECTURA con timeout (12 s):
      // sin tope, una conexión colgada dejaba el editor en
      // «cargando» eterno. (El comentario histórico decía que
      // la ESCRITURA no llevaba timeout «a propósito»; desde
      // la 1.24 Bloque 4 _guardar SÍ lo lleva — 12 s — y el
      // texto quedó corregido en el Yunque R3-M6-5.)
      final res = await Supabase.instance.client
          .rpc(
            'obtener_plan_cliente',
            params: {'p_cliente_id': _clienteId},
          )
          .timeout(const Duration(seconds: 12));
      if (!mounted) return;
      // La interpretación vive en interpretarObtenerPlanCliente
      // (GES-PLAN-PRIMERO): lista VACÍA = cliente sin plan
      // (editor en blanco en modo creación); nulo o forma
      // inesperada = FALLO de carga (1.36 H-C2 / Yunque
      // R3-M6-5: nunca un formulario vacío guardable encima
      // del plan que el servidor sí tiene).
      switch (interpretarObtenerPlanCliente(res)) {
        case CargaPlanClienteFallo():
          setState(() {
            _falloCarga = true;
            _cargando = false;
          });
        case CargaPlanClienteSinPlan():
          setState(() {
            _ctrl.text = '';
            _contenidoCargado = '';
            // A10-15·k: resolución del objetivo compartida.
            final objRes = resolverObjetivoCarga(
                objetivoPlan: '',
                objetivoSolicitud: widget.objetivoSolicitud);
            _ctrlObjetivo.text = objRes.campo;
            _objetivoCargado = objRes.base;
            if (objRes.desdeSolicitud) {
              _objetivoDesdeSolicitud = true;
            }
            _pintarMacros(const MacrosPlan());
            _actualizadoPor = null;
            _creadoPor = null;
            _actualizadoEn = null;
          });
        case CargaPlanClienteConPlan(
            :final contenido,
            :final macros,
            :final objetivo,
            :final actualizadoPor,
            :final creadoPor,
            :final actualizadoEn
          ):
          setState(() {
            _ctrl.text = contenido;
            _contenidoCargado = contenido;
            // 1.46 · G146-02 (S-06): el objetivo del plan
            // se PINTA por fin (la RPC lo devolvía y el
            // editor lo tiraba) — y en un ajuste, el de la
            // solicitud manda sobre el guardado.
            // A10-15·k: resolución del objetivo compartida
            // (G146-02: en un ajuste, la solicitud manda).
            final objRes = resolverObjetivoCarga(
                objetivoPlan: objetivo,
                objetivoSolicitud: widget.objetivoSolicitud);
            _ctrlObjetivo.text = objRes.campo;
            _objetivoCargado = objRes.base;
            if (objRes.desdeSolicitud) {
              _objetivoDesdeSolicitud = true;
            }
            _pintarMacros(macros);
            // (1.36 H-B4 136-961) la metadata se etiqueta con
            // el campo REAL: quien actualizó si el servidor lo
            // trae; si no, se dice «Creado por».
            _actualizadoPor = actualizadoPor;
            _creadoPor = creadoPor;
            _actualizadoEn = actualizadoEn;
          });
      }
      await _activarBorradorSiListo(preleido: futuroBorrador);
      if (!mounted) return;
      // 1.46 · G146-05 (S-08): la carga solo termina
      // DESPUÉS de leer el borrador (ver la vía invitado).
      setState(() => _cargando = false);
    } catch (e) {
      // 1.25 T123 (F6-06): mensaje en claro; la excepción
      // va a la bitácora, no a la cara del usuario.
      AppLog.error('plan_nutricional', 'cargar_fallo', d: '$e');
      if (mounted) {
        setState(() {
          _falloCarga = true;
          _cargando = false;
        });
        mostrarSnack(context,
            'No se pudo cargar el plan. Revisa la conexión '
            'e inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
    }
  }

  /// 1.45 · IA-PLAN-145: tras la carga del plan real, si
  /// la solicitud trae un borrador de IA `listo` con
  /// contenido, el editor entra en modo borrador: el
  /// texto se precarga con el borrador (la base cargada
  /// NO se toca: salir sin guardar sigue pidiendo
  /// confirmación y el plan del servidor no se mueve
  /// hasta el Guardar). LA GUARDA DURA NO SE RELAJA: con
  /// la carga fallida, con el invitado convertido o sin
  /// lectura buena del borrador, este método no hace
  /// nada y el editor es el de siempre — jamás un
  /// formulario vacío editable sobre un plan existente.
  /// A10-07·k: la lectura estricta del borrador IA como
  /// futuro que NUNCA lanza: devuelve (borrador, error).
  /// Sin solicitud o con el editor bloqueado, resuelve a
  /// (null, null) sin tocar la red.
  Future<({BorradorPlanIa? borrador, Object? error})>
      _leerBorradorCapturado() async {
    final sid = widget.solicitudId;
    if (sid == null || _bloqueadoConvertido) {
      return (borrador: null, error: null);
    }
    try {
      final b = await PlanesSolicitudesService()
          .planIaObtenerEstricto(sid);
      return (borrador: b, error: null);
    } catch (e) {
      return (borrador: null, error: e);
    }
  }

  Future<void> _activarBorradorSiListo({
    Future<({BorradorPlanIa? borrador, Object? error})>? preleido,
  }) async {
    final sid = widget.solicitudId;
    if (sid == null || _falloCarga || _bloqueadoConvertido) {
      return;
    }
    // 1.46 · G146-05 (S-08): la lectura va por la vía
    // ESTRICTA: si falla (red/RPC), la pantalla lo DICE
    // con su reintento — antes el servicio tragaba el
    // error, devolvía null y el editor se abría como si
    // no hubiera borrador, en silencio.
    final lectura = await (preleido ?? _leerBorradorCapturado());
    if (lectura.error != null) {
      AppLog.error('plan_nutricional', 'plan_ia_obtener_fallo',
          d: '${lectura.error}');
      if (mounted) setState(() => _falloLecturaBorrador = true);
      return;
    }
    final b = lectura.borrador;
    if (!mounted) return;
    // A10-26·k (1.50): los macros TECLEADOS a mano se
    // preservan en el (re)intento del borrador IA — la misma
    // regla que ya protegía el texto. Si el borrador trae
    // macros y el usuario ya editó los suyos, la propuesta
    // de la IA NO se aplica (se descarta) y se avisa.
    final macrosEditadosAMano = _macrosTecleados() != _macrosCargados;
    final propuestaIaDescartada =
        b != null && b.listoParaRevisar && b.traeMacros && macrosEditadosAMano;
    if (_falloLecturaBorrador) {
      setState(() => _falloLecturaBorrador = false);
    }
    if (b == null || !b.listoParaRevisar) return;
    final listo = b;
    setState(() {
      _modoBorrador = true;
      _textoDePlantilla = false;
      _avisoWaBorrador = listo.avisoWa;
      // P-GES-70: procedencia en tres líneas, calculada del
      // propio borrador (macros como DATO, nunca del texto).
      // 20×20 T3 · S03-235: si la propuesta de macros se
      // DESCARTÓ (se conservaron los tecleados a mano), la
      // procedencia NO los lista como del borrador: dice
      // que no se aplicaron.
      _procBorrador = lineasProcedenciaBorrador(
        traeTexto: true,
        traeMacros: listo.traeMacros && !propuestaIaDescartada,
        kcal: propuestaIaDescartada ? null : listo.kcal,
        proteinaG: propuestaIaDescartada ? null : listo.proteinaG,
        carbosG: propuestaIaDescartada ? null : listo.carbosG,
        grasasG: propuestaIaDescartada ? null : listo.grasasG,
        objetivo: (widget.objetivoSolicitud?.trim().isNotEmpty ?? false)
            ? widget.objetivoSolicitud!
            : _ctrlObjetivo.text,
      );
      // P-GES-70: la relectura del borrador NO pisa lo que
      // ya se tecleó en esta sesión (solo sustituye si el
      // campo sigue tal como cargó).
      if (_ctrl.text == _contenidoCargado || _ctrl.text.trim().isEmpty) {
        _ctrl.text = listo.contenido!;
      }
      // 1.46 · G146-01: los macros del borrador se
      // pintan COMO DATO cuando el servidor los trae:
      // lo que se ve ES la propuesta que el Guardar
      // aprobará — nunca los del plan anterior a
      // escondidas (el Exhibit A de Angélica).
      if (listo.traeMacros && !macrosEditadosAMano) {
        _pintarMacros(MacrosPlan(
          kcal: listo.kcal,
          proteinaG: listo.proteinaG,
          carbosG: listo.carbosG,
          grasasG: listo.grasasG,
        ));
      }
      // Vía invitado: el objetivo de la solicitud
      // precarga el campo si el plan aún no tiene el
      // suyo (el Guardar exige objetivo no vacío).
      if (widget.esInvitado && _ctrlObjetivo.text.trim().isEmpty) {
        final obj = widget.objetivoSolicitud?.trim() ?? '';
        if (obj.isNotEmpty) _ctrlObjetivo.text = obj;
      }
    });
    // A10-26·k: aviso SOLO cuando un valor se descartó (la
    // propuesta de macros de la IA, por preservar los
    // tecleados a mano).
    if (propuestaIaDescartada && mounted) {
      mostrarSnack(context,
          'Tus macros editados a mano se conservaron; los del '
          'borrador de IA no se aplicaron.',
          significado: SignificadoChip.alerta);
    }
  }

  /// 1.46 · G146-05: reintento de SOLO la lectura del
  /// borrador (el plan real ya cargó bien).
  Future<void> _reintentarBorrador() async {
    setState(() => _falloLecturaBorrador = false);
    await _activarBorradorSiListo();
  }

  /// 1.46 · G146-03 (S-03): reintenta SOLO el cierre
  /// del borrador (el plan ya quedó guardado): si
  /// entra, el editor sale como un guardado normal.
  Future<void> _reintentarCierreIa() async {
    final sid = widget.solicitudId;
    if (sid == null) return;
    // 20×20 T3 · S03-236: guarda SÍNCRONA de reentrada,
    // como _descartarBorrador — un doble toque ya no
    // repite planIaResolver('aprobado') ni el aviso WA.
    if (_guardando) return;
    setState(() => _guardando = true);
    try {
      await PlanesSolicitudesService()
          .planIaResolver(sid, 'aprobado', avisoWa: _avisoWaBorrador);
      if (mounted) {
        mostrarSnack(context, 'Borrador cerrado. Plan guardado.',
            significado: SignificadoChip.exito);
        Navigator.pop(context, true);
      }
    } catch (e) {
      AppLog.error('plan_nutricional', 'plan_ia_resolver_fallo',
          d: '$e');
      if (mounted) {
        setState(() => _guardando = false);
        mostrarSnack(
            context,
            'No se pudo cerrar el borrador. '
            '${mensajeErrorPlanesIa(e)}',
            significado: SignificadoChip.error);
      }
    }
  }

  /// «Descartar borrador» de la banda: cierra el
  /// borrador como descartado en el servidor y sale del
  /// editor (el plan de la persona queda como estaba).
  Future<void> _descartarBorrador() async {
    final sid = widget.solicitudId;
    if (sid == null) return;
    // A10-25·k: guarda síncrona ANTES del diálogo — con
    // el diálogo abierto, un segundo toque (u otro botón
    // de guardado) no entra; se libera al cancelar o al
    // terminar.
    if (_guardando) return;
    setState(() => _guardando = true);
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Descartar borrador',
      mensaje: 'El borrador hecho por la IA se cierra '
          'como descartado. El plan guardado de esta '
          'persona no se toca.',
      aceptar: 'Descartar',
      cancelar: 'Seguir revisando',
      icono: Icons.delete_outline_rounded,
      peligro: true,
    );
    if (!ok || !mounted) {
      if (mounted) setState(() => _guardando = false);
      return;
    }
    try {
      await PlanesSolicitudesService()
          .planIaResolver(sid, 'descartado');
      if (mounted) {
        mostrarSnack(context, 'Borrador descartado.',
            significado: SignificadoChip.exito);
        Navigator.pop(context, false);
      }
    } catch (e) {
      if (mounted) {
        // 1.46 · G146-09 (S-13): el error se nombra
        // (antes todo fallo era «revisa la conexión»).
        mostrarSnack(
            context,
            'No se pudo descartar el borrador. '
            '${mensajeErrorPlanesIa(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _guardar() async {
    // A10-25·k: guarda síncrona de reentrada a la entrada
    // misma, antes de cualquier validación.
    if (_guardando) return;
    // Autoauditoría 1.22 #2 (P-3): revalidar el permiso EN el
    // guardado, no solo en el botón que lo invoca (puedeEditar
    // se calculó al pintar; la sesión pudo cambiar con la
    // pantalla abierta). Fail-closed.
    if (!(AuthService().isOwner ||
        PermisosEntrenador().canEditNutrition)) {
      mostrarSnack(context,
          'No tienes permiso para editar planes nutricionales',
          significado: SignificadoChip.error);
      return;
    }
    if (_bloqueadoConvertido || _falloCarga) return;
    final texto = _ctrl.text.trim();
    if (texto.isEmpty) {
      mostrarSnack(context, 'El plan no puede estar vacío', significado: SignificadoChip.alerta);
      return;
    }
    // La RPC viva rebota objetivo vacío: se valida aquí con
    // mensaje claro en vez de dejar llegar el error crudo.
    if (widget.esInvitado && _ctrlObjetivo.text.trim().isEmpty) {
      mostrarSnack(context, 'El objetivo del plan no puede estar vacío', significado: SignificadoChip.alerta);
      return;
    }
    // 1.46 · G146-09 (S-13): el tope de 30.000
    // caracteres se valida AQUÍ, con su nombre — antes
    // rebotaba en el servidor y se disfrazaba de error
    // de conexión («Revisa la conexión»).
    if (texto.length > 30000) {
      mostrarSnack(context,
          'El plan supera los 30.000 caracteres permitidos '
          '(${texto.length}). Acórtalo antes de guardar.',
          significado: SignificadoChip.alerta);
      return;
    }
    // PLAN-MACROS: un campo con texto que no sea un entero
    // válido detiene el guardado con el aviso en llano
    // (campo vacío = sin dato, válido).
    // A10-28·k: el aviso NOMBRA el campo inválido, no la
    // lista genérica de los cuatro.
    final macros = _macrosTecleados();
    if (macros == null) {
      mostrarSnack(context,
          '${_errorMacroTecleado() ?? 'Revisa los macros'} '
          '(o déjalo vacío).',
          significado: SignificadoChip.alerta);
      return;
    }
    // 1.46 · G146-01 (S-02): la limpieza explícita —
    // en modo borrador, lo pintado ES la propuesta
    // entera; y si el staff tocó los campos de macros,
    // lo tecleado manda tal cual (vacío = vacío de
    // verdad). En cualquier otro caso el servidor
    // conserva como hasta hoy.
    final limpiarMacros = _modoBorrador || macros != _macrosCargados;
    // 20×20 T3 · S03-238: lo que se ENVÍA se captura
    // ANTES del await — las bases «guardado» se fijan
    // desde lo enviado, no desde los controllers vivos:
    // teclear durante la RPC ya no deja esa edición
    // marcada como guardada.
    final objetivoEnviado = _ctrlObjetivo.text;
    setState(() => _guardando = true);
    try {
      // 1.43 PLAN-CIERRE: la orquestación sellada decide la
      // vía. Invitado: solo su RPC gemela (al guardar, la
      // solicitud pendiente del invitado queda atendida en
      // el servidor; no hay paso extra en la app y el
      // destino sellado hace imposible que este guardado
      // caiga en la tabla de clientes). Cliente: su RPC de
      // siempre y, tras el éxito, la marca best-effort de
      // su(s) solicitud(es) — su fallo jamás entra en este
      // catch ni se muestra: el plan ya quedó guardado.
      await ejecutarGuardadoPlan(
        destino: widget.destino,
        guardarInvitado: (invitadoId) async {
          await Supabase.instance.client
              .rpc('guardar_plan_invitado',
                  params: paramsGuardarPlanInvitado(
                    invitadoId: invitadoId,
                    objetivo: objetivoEnviado,
                    contenido: texto,
                    macros: macros,
                    limpiarMacros: limpiarMacros,
                  ))
              .timeout(const Duration(seconds: 12));
        },
        guardarCliente: (clienteId) async {
          await Supabase.instance.client
              .rpc('guardar_plan_nutricional', params: {
                'p_cliente_id': clienteId,
                'p_contenido': texto,
                ...macros.aParams(),
                // 1.46 · G146-02 (S-06): el objetivo
                // VIAJA por fin (la RPC lo acepta desde
                // el paquete de servidor de la 1.46);
                // vacío = conservar el guardado.
                'p_objetivo': objetivoEnviado.trim().isEmpty
                    ? null
                    : objetivoEnviado.trim(),
                // 1.46 · G146-01 (S-02).
                'p_limpiar_macros': limpiarMacros,
              })
              // 1.24 Bloque 4: timeout de escritura (12 s).
              .timeout(const Duration(seconds: 12));
        },
        marcarAtendidaCliente: (clienteId) async {
          // Yunque 1.43 (C-03): la marca sale SIN
          // esperarla. Esperada, con la red colgada
          // retenía el «Plan guardado» hasta 12 s con
          // el plan ya guardado en el servidor. El
          // servicio traga su propio fallo (best-effort
          // declarado de la pieza); el callback vuelve
          // al instante y la confirmación no se demora.
          unawaited(PlanesSolicitudesService()
              .intentarMarcarAtendidaCliente(clienteId));
        },
      );
      // 1.45 · IA-PLAN-145: en modo borrador, el Guardar
      // de siempre APRUEBA: tras guardar el plan, el
      // borrador se cierra como aprobado con el
      // interruptor del aviso tal como quedó en la
      // banda. Si ese cierre falla, el plan YA guardado
      // no se deshace: se dice en el snack y el borrador
      // sigue `listo` en la bandeja (sin limbo invisible).
      var cierreIaFallo = false;
      if (_modoBorrador && widget.solicitudId != null) {
        try {
          await PlanesSolicitudesService().planIaResolver(
              widget.solicitudId!, 'aprobado',
              avisoWa: _avisoWaBorrador);
        } catch (e) {
          AppLog.error('plan_nutricional', 'plan_ia_resolver_fallo',
              d: '$e');
          cierreIaFallo = true;
        }
      }
      if (mounted) {
        // 136-960: lo recién guardado ES la base — el
        // pop de salida no debe pedir confirmación.
        // S03-238: la base es lo ENVIADO (capturado
        // antes del await), no los controllers vivos.
        _contenidoCargado = texto;
        _objetivoCargado = objetivoEnviado;
        _macrosCargados = macros;
      }
      if (cierreIaFallo) {
        // 1.46 · G146-03 (S-03): el plan YA se guardó,
        // pero el editor NO sale: se queda con el cierre
        // pendiente a la vista y su reintento — salir en
        // silencio con un snack era el limbo (el
        // borrador quedaba `listo` y re-aprobable con
        // doble aviso).
        if (mounted) {
          setState(() {
            _guardando = false;
            _cierreIaPendiente = true;
          });
          mostrarSnack(context,
              'Plan guardado. El borrador de IA no se pudo '
              'cerrar: usa «Reintentar cierre» para terminar.',
              significado: SignificadoChip.alerta);
        }
        return;
      }
      if (mounted) {
        mostrarSnack(context, 'Plan guardado',
            significado: SignificadoChip.exito);
        Navigator.pop(context, true);
      }
    } catch (e) {
      AppLog.error('plan_nutricional', 'guardar_fallo', d: '$e');
      if (mounted) {
        setState(() => _guardando = false);
        // 1.46 · G146-09 (S-13): el error se nombra —
        // permiso, convertido o conexión, cada uno con
        // su frase (antes todo era «revisa la conexión»).
        mostrarSnack(
            context,
            'No se pudo guardar el plan. '
            '${mensajeErrorPlanesIa(e)}',
            significado: SignificadoChip.error);
      }
    }
  }

  Future<void> _usarPlantillaPersonal() async {
    final prefs = await SharedPreferences.getInstance();
    final plantilla =
        prefs.getString('plantilla_nutricional_personal');
    if (plantilla == null || plantilla.isEmpty) {
      if (mounted) {
        mostrarSnack(context, 'No tienes plantilla guardada. Escribe un plan y usa "Guardar como plantilla".', significado: SignificadoChip.alerta);
      }
      return;
    }
    if (_ctrl.text.trim().isNotEmpty && mounted) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Reemplazar texto'),
          content: const Text(
              '¿Reemplazar el texto actual con tu plantilla?'),
          actions: [
            TextButton(
                onPressed: () =>
                    Navigator.pop(ctx, false),
                child: const Text('Cancelar')),
            TextButton(
                onPressed: () =>
                    Navigator.pop(ctx, true),
                child: const Text('Reemplazar')),
          ],
        ),
      );
      if (ok != true) return;
    }
    // 20×20 T3 · S03-239: aplicar la plantilla sale del
    // modo borrador ENTERO — texto de plantilla con el
    // modo IA vivo aprobaba la plantilla como borrador
    // de IA (con su aviso WA y su procedencia). Y el
    // setState final revalida mounted tras los awaits.
    if (!mounted) return;
    setState(() {
      _ctrl.text = plantilla;
      _textoDePlantilla = true;
      _modoBorrador = false;
      _avisoWaBorrador = false;
      _procBorrador = const [];
    });
  }

  Future<void> _guardarComoPlantilla() async {
    final texto = _ctrl.text.trim();
    if (texto.isEmpty) {
      mostrarSnack(context, 'Escribe un plan primero', significado: SignificadoChip.alerta);
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'plantilla_nutricional_personal', texto);
    if (mounted) {
      mostrarSnack(context, 'Plantilla personal guardada', significado: SignificadoChip.exito);
    }
  }

  /// PLAN-MACROS: un campo numérico de macro.
  Widget _campoMacro(
      TextEditingController ctrl, String etiqueta, bool editable) {
    return TextField(
      controller: ctrl,
      readOnly: !editable,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        labelText: etiqueta,
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadio.md),
        ),
      ),
    );
  }

  /// A3: distintivo visible del modo invitado — nadie edita
  /// un plan de App Plus creyendo que es el de un cliente.
  Widget _distintivoInvitado() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.lg, vertical: AppEspacio.sm),
      color: AppColores.doradoPlus.withValues(alpha: 0.18),
      child: Text(
        'INVITADO · App Plus',
        textAlign: TextAlign.center,
        style: AppTexto.etiqueta.copyWith(
            color: AppColores.texto(context),
            fontWeight: FontWeight.w700),
      ),
    );
  }

  /// A3: pantalla del modo invitado BLOQUEADO por conversión:
  /// explica por qué y a dónde ir, sin editor ni guardado.
  Widget _vistaBloqueadoConvertido() {
    return Column(
      children: [
        _distintivoInvitado(),
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(AppEspacio.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.lock_rounded,
                      size: 40, color: AppColores.alerta),
                  const SizedBox(height: AppEspacio.md),
                  const Text(
                    'Este invitado ya es cliente',
                    textAlign: TextAlign.center,
                    style: AppTexto.subtitulo,
                  ),
                  const SizedBox(height: AppEspacio.sm),
                  Text(
                    'Su plan nutricional ahora es el de cliente: '
                    'se edita desde su ficha de cliente, no desde '
                    'la de invitado.',
                    textAlign: TextAlign.center,
                    style: AppTexto.secundario.copyWith(
                        color:
                            AppColores.textoSecundario(context)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final puedeEditar = AuthService().isOwner ||
        PermisosEntrenador().canEditNutrition;

    // 1.36 H-C2 (136-960): salir con cambios sin
    // guardar pide confirmación (antes se perdían en
    // silencio al volver).
    return PopScope(
      // A10-27·k: el cierre IA pendiente también retiene la
      // salida (tras guardar, _hayCambios vuelve a false y el
      // cierre generado se descartaba en silencio).
      canPop: !_hayCambios && !_cierreIaPendiente,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        // A10-27·k: si la IA solo está en vuelo (guardando /
        // leyendo el borrador) y no hay texto de IA generado
        // sin aplicar ni cierre pendiente, se sale SIN
        // diálogo: la petición se abandona, no se pierde
        // trabajo generado.
        final textoIaSinAplicar = _modoBorrador && _hayCambios;
        if ((_guardando || _cargaEnVuelo) &&
            !debeConfirmarSalidaPorIa(
              textoIaGeneradoSinAplicar: textoIaSinAplicar,
              cierreIaPendiente: _cierreIaPendiente,
            )) {
          if (context.mounted) Navigator.of(context).pop();
          return;
        }
        final salir = await DialogoApp.confirmar(
          context,
          titulo: 'Cambios sin guardar',
          mensaje:
              'Tienes cambios en el plan que aún no se han guardado.',
          aceptar: 'Salir sin guardar',
          cancelar: 'Seguir editando',
          icono: Icons.warning_amber_rounded,
          peligro: true,
        );
        if (salir && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
      appBar: appBarIron(
        'Plan: ${widget.nombreCliente}',
        acciones: [
          // 1.46 · G146-10 (pedido de Jc): ver el plan
          // tal como lo verá la persona en su app, antes
          // de guardarlo.
          if (!_cargando && !_falloCarga && !_bloqueadoConvertido)
            IconButton(
              icon: const Icon(Icons.visibility_rounded),
              tooltip: 'Vista del cliente',
              onPressed: () async {
                // A10-28·k (SOL): con un macro inválido la
                // previa NO se abre enseñando los macros
                // cargados como si fueran los tecleados: se
                // nombra el campo y se queda en el editor.
                final errorMacro = _errorMacroTecleado();
                if (errorMacro != null) {
                  if (mounted) {
                    mostrarSnack(context,
                        '$errorMacro (o déjalo vacío).',
                        significado: SignificadoChip.alerta);
                  }
                  return;
                }
                // P-GES-70: la vista previa caza los huecos
                // (objetivo vacío, macros que faltan por
                // nombre) ANTES de enseñarla como si fuera
                // lo que se guardaría.
                final mPrev = _macrosTecleados() ?? _macrosCargados;
                final huecos = huecosDelPlan(
                  objetivo: _ctrlObjetivo.text,
                  kcal: mPrev.kcal,
                  proteinaG: mPrev.proteinaG,
                  carbosG: mPrev.carbosG,
                  grasasG: mPrev.grasasG,
                );
                if (huecos.isNotEmpty && mounted) {
                  final ver = await showDialog<bool>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: const Text('Falta por completar'),
                      content: Text(
                          'La vista previa enseña lo que se '
                          'guardaría, y hoy falta:\n\n'
                          '${huecos.map((h) => '• $h').join('\n')}'),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(c, false),
                            child: const Text('Seguir editando')),
                        FilledButton(
                            onPressed: () => Navigator.pop(c, true),
                            child: const Text('Ver igualmente')),
                      ],
                    ),
                  );
                  if (ver != true || !mounted) return;
                }
                if (!mounted) return;
                Navigator.of(context).push(
                  RutaIron(
                    builder: (_) => VistaPlanCliente(
                      nombreCliente: widget.nombreCliente,
                      // 20×20 T3 · S03-242: con el objetivo
                      // vacío la vista previa enseña el
                      // vacío, no un «Plan nutricional»
                      // inventado que no es lo que se
                      // guardaría.
                      objetivo: _ctrlObjetivo.text.trim(),
                      contenido: _ctrl.text,
                      macros: _macrosTecleados() ?? _macrosCargados,
                    ),
                  ),
                );
              },
            ),
          if (puedeEditar && !_cargando && !_falloCarga && !_bloqueadoConvertido && !_cierreIaPendiente)
            IconButton(
              // (1.36 H-B4 136-961) el guardado se ve en el
              // propio botón.
              icon: _guardando
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child:
                          CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save_rounded),
              onPressed:
                  _guardando ? null : _guardar,
              tooltip: 'Guardar',
            ),
        ],
      ),
      body: _bloqueadoConvertido
          ? _vistaBloqueadoConvertido()
          : _cargando
          ? const Center(
              child: CircularProgressIndicator())
          : _falloCarga
              // Yunque R3-M6-5: sin el plan real no hay
              // editor: error con reintento, nunca un campo
              // vacío guardable encima del plan del servidor.
              ? EstadoError(
                  titulo: 'No se pudo cargar el plan',
                  detalle: 'El plan guardado no se descargó; '
                      'editar ahora lo sobrescribiría a ciegas.',
                  onReintentar: _cargar,
                )
              : Column(
              children: [
                // A10-31·k (SOL): las bandas y los campos
                // fijos (borrador, avisos, objetivo, macros)
                // viven en una zona deslizable de altura
                // flexible: en pantallas de poca altura la
                // columna desbordaba y la pantalla se rompía.
                // En tamaño normal se ven igual, en el mismo
                // orden, y el campo del plan se queda con el
                // espacio restante como hasta ahora.
                Flexible(
                  fit: FlexFit.loose,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                // 1.45 · IA-PLAN-145: la banda del modo
                // borrador — qué es este texto, el
                // interruptor del aviso y el descarte.
                if (_modoBorrador)
                  Container(
                    width: double.infinity,
                    color: AppColores.naranja
                        .withValues(alpha: 0.12),
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppEspacio.lg,
                        vertical: AppEspacio.sm),
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.auto_awesome_rounded,
                                size: 18,
                                color: AppColores.naranja),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                // P-GES-70: usar la plantilla
                                // apaga la etiqueta de IA.
                                _textoDePlantilla
                                    ? 'Texto desde tu plantilla — '
                                        'revísalo antes de guardar'
                                    : 'Borrador hecho por IA — '
                                        'revísalo antes de guardar',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700),
                              ),
                            ),
                            TextButton(
                              // P-GES-70: durante el guardado
                              // el descarte queda bloqueado.
                              onPressed: _guardando
                                  ? null
                                  : _descartarBorrador,
                              child:
                                  const Text('Descartar borrador'),
                            ),
                          ],
                        ),
                        // P-GES-70: procedencia en 3 líneas.
                        if (!_textoDePlantilla)
                          for (final linea in _procBorrador)
                            Padding(
                              padding:
                                  const EdgeInsets.only(top: 2),
                              child: Text(linea,
                                  style: AppTexto.secundario),
                            ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: const Text(
                              'Avisar por WhatsApp al guardar'),
                          value: _avisoWaBorrador,
                          onChanged: (puedeEditar && !_guardando)
                              ? (v) => setState(
                                  () => _avisoWaBorrador = v)
                              : null,
                        ),
                      ],
                    ),
                  ),
                // 1.46 · G146-05 (S-08): la lectura del
                // borrador falló — se dice, con reintento,
                // en vez de abrir el editor en silencio.
                if (_falloLecturaBorrador)
                  Container(
                    width: double.infinity,
                    color:
                        AppColores.error.withValues(alpha: 0.10),
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppEspacio.lg,
                        vertical: AppEspacio.sm),
                    child: Row(
                      children: [
                        Icon(Icons.cloud_off_rounded,
                            size: 18, color: AppColores.error),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'No se pudo leer el borrador de IA. '
                            'Si esta solicitud tenía uno, no se '
                            'cargó.',
                            style: TextStyle(
                                fontWeight: FontWeight.w600),
                          ),
                        ),
                        TextButton(
                          onPressed: _reintentarBorrador,
                          child: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  ),
                // 1.46 · G146-03 (S-03): el plan se guardó
                // pero el borrador quedó sin cerrar — el
                // cierre pendiente queda a la vista con su
                // reintento, no en un snack que se va.
                if (_cierreIaPendiente)
                  Container(
                    width: double.infinity,
                    color: AppColores.alerta
                        .withValues(alpha: 0.12),
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppEspacio.lg,
                        vertical: AppEspacio.sm),
                    child: Row(
                      children: [
                        Icon(Icons.warning_amber_rounded,
                            size: 18, color: AppColores.alerta),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'El plan se guardó, pero el '
                            'borrador de IA quedó sin cerrar.',
                            style: TextStyle(
                                fontWeight: FontWeight.w600),
                          ),
                        ),
                        TextButton(
                          onPressed:
                              _guardando ? null : _reintentarCierreIa,
                          child: const Text('Reintentar cierre'),
                        ),
                      ],
                    ),
                  ),
                if (widget.esInvitado) _distintivoInvitado(),
                if (_actualizadoPor != null || _creadoPor != null)
                  Padding(
                    padding: const EdgeInsets.all(AppEspacio.sm),
                    child: Text(
                      _actualizadoPor != null
                          ? 'Última actualización: $_actualizadoPor'
                              '${_actualizadoEn != null ? ' • ${_actualizadoEn!.day}/${_actualizadoEn!.month}/${_actualizadoEn!.year}' : ''}'
                          : 'Creado por: $_creadoPor',
                      // (1.36 H-B4 136-961) token, no gris crudo.
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.textoSecundario(context)),
                    ),
                  ),
                // (1.36 H-B4 136-961) el modo solo lectura se
                // SEÑALA, no se descubre al teclear.
                if (!puedeEditar)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppEspacio.lg),
                    child: Row(
                      children: [
                        Icon(Icons.lock_rounded,
                            size: 16,
                            color:
                                AppColores.textoSecundario(context)),
                        const SizedBox(width: 6),
                        Text('Solo lectura',
                            style: AppTexto.secundario.copyWith(
                                color: AppColores.textoSecundario(
                                    context))),
                      ],
                    ),
                  ),
                if (puedeEditar)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppEspacio.lg),
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(
                                Icons.auto_awesome_rounded,
                                size: 16),
                            label: const Text(
                                'Usar mi plantilla',
                                style: AppTexto.metadato),
                            // P-GES-70: plantillas bloqueadas
                            // durante el guardado.
                            onPressed: _guardando
                                ? null
                                : _usarPlantillaPersonal,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(
                                Icons.bookmark_add_rounded,
                                size: 16),
                            label: const Text(
                                'Guardar como plantilla',
                                style: AppTexto.metadato),
                            onPressed: _guardando
                                ? null
                                : _guardarComoPlantilla,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
                // 1.46 · G146-02 (S-06): el objetivo se
                // edita en AMBAS vías — en cliente el campo
                // ni se pintaba (y el guardado lo pisaba
                // con la constante del servidor).
                ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppEspacio.lg),
                    child: TextField(
                      controller: _ctrlObjetivo,
                      // P-GES-70: campos bloqueados al guardar.
                      readOnly: !puedeEditar || _guardando,
                      decoration: InputDecoration(
                        labelText: 'Objetivo del plan',
                        hintText: 'Ej.: bajar de peso, ganar masa…',
                        border: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(AppRadio.md),
                        ),
                      ),
                    ),
                  ),
                  if (_objetivoDesdeSolicitud)
                    Padding(
                      padding: const EdgeInsets.only(
                          left: AppEspacio.lg,
                          right: AppEspacio.lg,
                          top: 4),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Objetivo tomado de la solicitud — '
                          'revísalo antes de guardar',
                          style: AppTexto.secundario.copyWith(
                              color: AppColores.naranjaOscuro),
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                ],
                // PLAN-MACROS: los 4 campos numéricos junto
                // al objetivo — alimentan la mini ficha del
                // plan en la app de Clientes. Vacíos = el
                // plan queda sin macros y su tarjeta se ve
                // como siempre; nunca se inventa una cifra.
                Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppEspacio.lg),
                  // F2C-09 (1.48): las macros van en 2×2,
                  // no cuatro campos densos forzados en
                  // una sola fila ilegible a 360 dp.
                  child: Column(
                    children: [
                      Row(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          Expanded(
                              child: _campoMacro(_ctrlKcal, 'Kcal',
                                  (puedeEditar && !_guardando))),
                          const SizedBox(width: 8),
                          Expanded(
                              child: _campoMacro(
                                  _ctrlProteina, 'Proteína (g)',
                                  (puedeEditar && !_guardando))),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          Expanded(
                              child: _campoMacro(
                                  _ctrlCarbos, 'Carbos (g)',
                                  (puedeEditar && !_guardando))),
                          const SizedBox(width: 8),
                          Expanded(
                              child: _campoMacro(
                                  _ctrlGrasas, 'Grasas (g)',
                                  (puedeEditar && !_guardando))),
                        ],
                      ),
                    ],
                  ),
                ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppEspacio.lg),
                    child: TextField(
                      controller: _ctrl,
                      maxLines: null,
                      expands: true,
                      // P-GES-70: bloqueado durante el guardado.
                      readOnly: !puedeEditar || _guardando,
                      textAlignVertical:
                          TextAlignVertical.top,
                      decoration: InputDecoration(
                        hintText: puedeEditar
                            ? 'Escribe el plan nutricional...\n\nDESAYUNO\n...\n\nALMUERZO\n...'
                            : 'Sin plan asignado.',
                        border: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(AppRadio.md),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
      ),
    );
  }
}
