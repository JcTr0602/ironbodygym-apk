/// 1.42 · PLANES-INICIO: solicitudes de plan nutricional
/// pendientes de atender, para la señal de Inicio.
///
/// El hueco (Jc, en campo, 2026-12-02): un cliente pidió
/// plan dos veces en el día y la app no lo anunció en
/// ninguna parte — solo existía el aviso de Telegram del
/// puente. La fuente es la MISMA de siempre:
/// `privado.cliente_plan_solicitudes` (pendiente =
/// `atendida` no cierta), la que el puente lista para su
/// aviso y la que `guardar_plan_invitado` atiende al
/// guardar. El puente la lee con guarda service_role; la
/// app la lee desde hoy con la RPC hermana de staff
/// `plan_solicitudes_pendientes_listar`, con la puerta de
/// `obtener_plan_cliente` (admin o entrenador activo con
/// can_view_progress: quien puede leer un plan, puede ver
/// quién lo pidió).
library;

import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_log.dart';
import 'invitados.dart' show instanteServidorHabana;

/// Una solicitud de plan sin atender, tal como la trae la
/// RPC (fila de `cliente_plan_solicitudes`).
class SolicitudPlanPendiente {
  final int id;
  final int? clienteId;
  final String? invitadoId;
  final String nombre;
  final String? tipo;
  final String? objetivo;
  final DateTime? creadoEn;

  // 1.45 · IA-PLAN-145: el estado del borrador de IA de
  // esta solicitud (columnas ia_* que el listado extendido
  // devuelve desde la fundación de servidor; null = la
  // solicitud no tiene borrador — o el servidor aún no
  // devuelve las columnas y la fila se lee como siempre).
  final String? iaEstado;
  final DateTime? iaEn;
  final String? iaError;
  final String? avisoEstado;

  const SolicitudPlanPendiente({
    required this.id,
    this.clienteId,
    this.invitadoId,
    required this.nombre,
    this.tipo,
    this.objetivo,
    this.creadoEn,
    this.iaEstado,
    this.iaEn,
    this.iaError,
    this.avisoEstado,
  });

  bool get esInvitado => invitadoId != null;

  /// El rótulo del tipo para la lista: solo se pinta si la
  /// solicitud trae tipo ('ajuste' = ya tiene plan y pide
  /// un cambio; cualquier otro valor se muestra tal cual,
  /// capitalizado).
  String? get rotuloTipo {
    final t = tipo?.trim() ?? '';
    if (t.isEmpty) return null;
    if (t == 'ajuste') return 'Ajuste de plan';
    return t[0].toUpperCase() + t.substring(1);
  }
}

/// Parsea la respuesta de la RPC (lista de filas). Tolerante
/// por fila (una fila dañada se salta, no tumba la lista);
/// una respuesta que no es lista es FALLO (lanza), para que
/// el llamador la trate como «sin verificar» y nunca como
/// un cero verificado — la disciplina ND7 de la casa.
List<SolicitudPlanPendiente> parseSolicitudesPlanPendientes(
    dynamic res) {
  if (res == null) return const [];
  if (res is! List) {
    throw const FormatException(
        'plan_solicitudes_pendientes_listar: respuesta no es lista');
  }
  final out = <SolicitudPlanPendiente>[];
  for (final cruda in res) {
    if (cruda is! Map) continue;
    final j = Map<String, dynamic>.from(cruda);
    final idCrudo = j['id'];
    final id = idCrudo is num
        ? idCrudo.toInt()
        : int.tryParse('${idCrudo ?? ''}');
    if (id == null) continue;
    final clienteCrudo = j['cliente_id'];
    final invitado = j['invitado_id']?.toString();
    out.add(SolicitudPlanPendiente(
      id: id,
      clienteId: clienteCrudo is num
          ? clienteCrudo.toInt()
          : int.tryParse('${clienteCrudo ?? ''}'),
      invitadoId:
          (invitado != null && invitado.isNotEmpty) ? invitado : null,
      nombre: (j['nombre']?.toString().trim().isNotEmpty ?? false)
          ? j['nombre'].toString().trim()
          : 'Sin nombre',
      tipo: j['tipo']?.toString(),
      objetivo: j['objetivo']?.toString(),
      creadoEn: instanteServidorHabana(j['creado_en']),
      iaEstado: j['ia_estado']?.toString(),
      iaEn: instanteServidorHabana(j['ia_en']),
      iaError: j['ia_error']?.toString(),
      avisoEstado: j['aviso_estado']?.toString(),
    ));
  }
  return out;
}

/// ¿La foto de solicitudes pinta la fila de Inicio? Solo
/// con lectura buena Y al menos una pendiente: sin foto
/// (null, aún sin verificar) la fila no existe — no se
/// afirma un cero que no se leyó.
bool hayPlanesPendientes(List<SolicitudPlanPendiente>? foto) =>
    foto != null && foto.isNotEmpty;

/// 1.45 · IA-PLAN-145: el borrador de IA de una
/// solicitud, tal como lo devuelve `plan_ia_obtener`
/// ({ok, existe, estado, contenido, aviso_wa, error, …}).
class BorradorPlanIa {
  final bool existe;
  final String? estado;
  final String? contenido;
  final bool avisoWa;
  final String? error;

  const BorradorPlanIa({
    required this.existe,
    this.estado,
    this.contenido,
    this.avisoWa = false,
    this.error,
  });

  /// La guarda dura del editor: el modo borrador SOLO
  /// existe con el borrador `listo` Y con contenido —
  /// cualquier otra forma deja el editor como siempre.
  bool get listoParaRevisar =>
      existe &&
      estado == 'listo' &&
      (contenido?.trim().isNotEmpty ?? false);
}

/// Parsea la respuesta de `plan_ia_obtener`. Una forma
/// inesperada NO es un borrador: devuelve null (el
/// llamador lo trata como «sin borrador», jamás como un
/// borrador vacío editable).
BorradorPlanIa? parseBorradorPlanIa(dynamic res) {
  if (res is! Map) return null;
  final j = Map<String, dynamic>.from(res);
  if (j['ok'] != true) return null;
  if (j['existe'] != true) {
    return const BorradorPlanIa(existe: false);
  }
  return BorradorPlanIa(
    existe: true,
    estado: j['estado']?.toString(),
    contenido: j['contenido']?.toString(),
    avisoWa: j['aviso_wa'] == true,
    error: j['error']?.toString(),
  );
}

/// Lector de las solicitudes pendientes (solo lectura,
/// con el tope de 12 s de las lecturas por RPC de la casa).
/// El RPC va inyectable para los tests, como en
/// PlusReportesService.
class PlanesSolicitudesService {
  PlanesSolicitudesService(
      {Future<dynamic> Function(
              String nombre, Map<String, dynamic>? params)?
          rpc})
      : _rpcInyectado = rpc;

  final Future<dynamic> Function(
      String nombre, Map<String, dynamic>? params)? _rpcInyectado;

  static const duracionTimeoutLecturaRpc = Duration(seconds: 12);

  Future<List<SolicitudPlanPendiente>> pendientes({int limite = 50}) async {
    final f = _rpcInyectado;
    final res = f != null
        ? await f('plan_solicitudes_pendientes_listar',
            {'p_limite': limite})
        : await Supabase.instance.client
            .rpc('plan_solicitudes_pendientes_listar',
                params: {'p_limite': limite})
            .timeout(duracionTimeoutLecturaRpc);
    return parseSolicitudesPlanPendientes(res);
  }

  /// 1.43 · PLAN-CIERRE: marca atendida(s) la(s)
  /// solicitud(es) pendientes de un CLIENTE tras guardar
  /// su plan. La RPC `plan_solicitud_marcar_atendida`
  /// (p_cliente_id text, espejo de guardar_plan_
  /// nutricional) hace en el servidor el UPDATE que
  /// `guardar_plan_invitado` ya hace para invitados:
  /// `UPDATE privado.cliente_plan_solicitudes
  /// SET atendida = true WHERE cliente_id = …
  /// AND COALESCE(atendida, false) = false`.
  /// Esta forma cruda PROPAGA el error, como
  /// [pendientes]; el llamador de guardado usa
  /// [intentarMarcarAtendidaCliente], que es la vía
  /// best-effort.
  Future<void> marcarAtendidaCliente(String clienteId) async {
    final f = _rpcInyectado;
    if (f != null) {
      await f('plan_solicitud_marcar_atendida',
          {'p_cliente_id': clienteId});
      return;
    }
    await Supabase.instance.client
        .rpc('plan_solicitud_marcar_atendida',
            params: {'p_cliente_id': clienteId})
        .timeout(duracionTimeoutLecturaRpc);
  }

  /// Vía BEST-EFFORT del cierre: NUNCA lanza. Si la RPC
  /// falla — o aún no existe en el servidor porque su
  /// despliegue va con la entrega de la 1.43 — el plan
  /// ya guardado NO se deshace ni se muestra error: se
  /// registra el fallo en la bitácora (o en
  /// [registrarFallo], inyectable para tests) y se
  /// devuelve false. True solo si la marca respondió.
  Future<bool> intentarMarcarAtendidaCliente(String clienteId,
      {void Function(Object error)? registrarFallo}) async {
    try {
      await marcarAtendidaCliente(clienteId);
      return true;
    } catch (e) {
      if (registrarFallo != null) {
        registrarFallo(e);
      } else {
        AppLog.error('planes_solicitudes', 'marcar_atendida_fallo',
            d: '$e');
      }
      return false;
    }
  }

  // ==========================================================
  // 1.45 · IA-PLAN-145: el encargo, la lectura y el
  // cierre del borrador de IA (RPCs de la fundación de
  // servidor, con la puerta can_edit_nutrition en el
  // propio servidor). Estas formas PROPAGAN el error: la
  // bandeja y el editor deciden cómo mostrarlo.
  // ==========================================================

  Future<dynamic> _rpcIa(
      String nombre, Map<String, dynamic> params) async {
    final f = _rpcInyectado;
    if (f != null) return f(nombre, params);
    return Supabase.instance.client
        .rpc(nombre, params: params)
        .timeout(duracionTimeoutLecturaRpc);
  }

  /// Encarga el plan a la IA (o lo reintenta tras un
  /// fallo/descarte: la RPC reabre sumando un intento).
  /// Idempotente si ya hay un borrador en curso.
  Future<void> planIaPedir(int solicitudId,
      {required bool avisoWa}) async {
    await _rpcIa('plan_ia_pedir',
        {'p_solicitud_id': solicitudId, 'p_aviso_wa': avisoWa});
  }

  /// El borrador de una solicitud, o null si la lectura
  /// falló (red/RPC): el editor trata el null como «sin
  /// borrador» y se comporta como siempre — la guarda
  /// dura jamás abre el modo borrador sin la lectura
  /// buena.
  Future<BorradorPlanIa?> planIaObtener(int solicitudId) async {
    try {
      final res =
          await _rpcIa('plan_ia_obtener', {'p_solicitud_id': solicitudId});
      return parseBorradorPlanIa(res);
    } catch (e) {
      AppLog.error('planes_solicitudes', 'plan_ia_obtener_fallo',
          d: '$e');
      return null;
    }
  }

  /// Cierra el borrador como aprobado o descartado. Al
  /// aprobar con avisoWa, la RPC deja el aviso en
  /// `pendiente` para el enviador de la VM. NO guarda el
  /// plan: eso ya lo hizo el Guardar del editor.
  Future<void> planIaResolver(int solicitudId, String resultado,
      {bool? avisoWa}) async {
    await _rpcIa('plan_ia_resolver', {
      'p_solicitud_id': solicitudId,
      'p_resultado': resultado,
      if (avisoWa != null) 'p_aviso_wa': avisoWa,
    });
  }
}
