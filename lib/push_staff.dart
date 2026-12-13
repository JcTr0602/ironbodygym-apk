// Frente push del staff (F4 adaptado): el registro del
// token push contra el servidor — RPC
// registrar_token_push_staff / desvincular_token_push_staff
// (contrato PREPARADO en frentes_nuevos/push/servidor/09,
// SIN desplegar). La app se escribió contra el contrato
// antes del despliegue: si la RPC aún no existe
// (PGRST202/404) o la red falla, todo devuelve false y
// NADA se rompe — el login no depende del push, y el
// registro se reintenta en el próximo arranque con
// sesión. La identidad del staff la deriva el servidor
// de la sesión de Supabase (auth.uid()): aquí no viaja
// ningún identificador de la cuenta.
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'crash_report.dart';

/// La identidad push del aparato, tal como la expone el
/// nativo: installation_id persistente y el token FCM
/// vigente (null si aún no hay o si no hay GMS).
typedef IdentidadPush = ({String installationId, String? token});

/// El puente con el nativo del push (canal
/// ironbody_gym/push de MainActivity): espejo reducido
/// del NotificacionNativa de Clientes, con la familia
/// única del staff.
class PushNativa {
  static const _canal = MethodChannel('ironbody_gym/push');

  /// La identidad push del aparato, o null si el nativo
  /// no responde (p. ej. en tests sin canal).
  static Future<IdentidadPush?> identidadPush() async {
    try {
      final r = await _canal.invokeMethod('identidadPush');
      if (r is! Map) return null;
      final id = r['installationId']?.toString() ?? '';
      if (id.isEmpty) return null;
      final token = r['token']?.toString();
      return (
        installationId: id,
        token: (token == null || token.isEmpty) ? null : token,
      );
    } catch (_) {
      return null;
    }
  }

  /// SOLO el installation_id del aparato, sin pedir el
  /// token a FCM (G-INT-06): es lo que el logout necesita
  /// para desvincular. null si el nativo no responde.
  static Future<String?> instalacionId() async {
    try {
      final r = await _canal.invokeMethod('instalacionId');
      final id = r?.toString() ?? '';
      return id.isEmpty ? null : id;
    } catch (_) {
      return null;
    }
  }

  /// El permiso EFECTIVO del canal del staff (el que el
  /// push usa); null si el nativo no lo midió.
  static Future<bool?> permisoCanalStaff() async {
    try {
      final r = await _canal.invokeMethod('permisoCanalStaff');
      return r is bool ? r : null;
    } catch (_) {
      return null;
    }
  }

  /// El censo de Play Services: sin GMS no hay FCM (la
  /// instalación se registra igual, sin token, y el
  /// servidor lo sabe).
  static Future<bool> gmsDisponible() async {
    try {
      final r = await _canal.invokeMethod('gmsDisponible');
      return r == true;
    } catch (_) {
      return false;
    }
  }

  /// Marca una entidad como vista en la app CON la
  /// revisión que se enseñó: el servicio de FCM no
  /// repintará esa revisión ni una más vieja; una
  /// revisión NUEVA sí se pinta (es contenido nuevo).
  /// G-INT-08: sin la revisión, la marca bloqueaba
  /// cualquier revisión posterior durante todo el TTL.
  static Future<void> marcarPushVistaDeEntidad(
      String tipo, String id, {String? revision}) async {
    try {
      await _canal.invokeMethod('marcarPushVista', {
        'tipo': tipo,
        'id': id,
        if (revision != null) 'revision': revision,
      });
    } catch (_) {}
  }

  /// ¿El push ya entregó ALGUNA revisión de esta
  /// entidad (o su marca de vista)? G-INT-08: el canal
  /// ya lo exponía (pushEntregadoDeEntidad) y Dart no
  /// tenía wrapper: la bandeja lo usa para no enseñar
  /// dos veces el mismo aviso.
  static Future<bool> pushEntregadoDeEntidad(
      String tipo, String id) async {
    try {
      final r = await _canal.invokeMethod(
          'pushEntregadoDeEntidad', {'tipo': tipo, 'id': id});
      return r == true;
    } catch (_) {
      return false;
    }
  }

  /// Resetea el gobierno nativo de avisos (el «suena»
  /// por familia): lo invoca el cierre de sesión para
  /// que el gobierno de la cuenta que sale no herede a
  /// la siguiente (G-INT-08: el canal lo exponía y el
  /// logout nunca lo llamaba).
  static Future<void> resetearGobierno() async {
    try {
      await _canal.invokeMethod('resetearGobierno');
    } catch (_) {}
  }

  // G-INT-08: retirados los wrappers SIN consumidor —
  // pushYaEntregado y fijarSuenaFamilia no tenían ningún
  // llamador fuera de esta clase (la deduplicación exacta
  // vive dentro del servicio nativo y el «suena» nace con
  // su defecto). Los métodos del canal nativo se conservan
  // (espejo de Clientes): si una pantalla los necesita,
  // el wrapper vuelve en una línea.

  /// 1.45 (Avisos entre apps, P-4): REVIVE el wrapper que
  /// G-INT-08 retiró — ahora SÍ tiene consumidor: al tocar
  /// la notificación de actividad, la app lee la ruta que
  /// el nativo guardó del intent de apertura (se consume
  /// una vez: leerla la borra) y navega a Actividad con el
  /// filtro del autor. Lo consume main.dart al arrancar y
  /// al volver a primer plano.
  static Future<String?> rutaNotificacionPendiente() async {
    try {
      return await _canal.invokeMethod<String>(
          'rutaNotificacionPendiente');
    } catch (_) {
      return null;
    }
  }
}

/// Una llamada RPC inyectable (tests): por defecto, la
/// del cliente de Supabase con la sesión del staff.
typedef LlamadaRpcPush = Future<Object?> Function(
    String funcion, Map<String, dynamic> params);

Future<Object?> _rpcReal(
    String funcion, Map<String, dynamic> params) async {
  // A10-18·b: timeout dentro de la propia llamada — el
  // contrato «desvincular nunca bloquea el cierre de
  // sesión» no puede depender de que cada llamador acote.
  return Supabase.instance.client
      .rpc(funcion, params: params)
      .timeout(const Duration(seconds: 12));
}

/// El registro del token del staff contra el servidor.
class PushRegistroStaff {
  final LlamadaRpcPush _rpc;
  final Future<IdentidadPush?> Function() _identidad;
  final Future<String?> Function() _instalacion;
  final Future<bool?> Function() _permiso;
  final Future<bool> Function() _gms;

  PushRegistroStaff({
    LlamadaRpcPush? rpc,
    Future<IdentidadPush?> Function()? identidad,
    Future<String?> Function()? instalacion,
    Future<bool?> Function()? permiso,
    Future<bool> Function()? gms,
  })  : _rpc = rpc ?? _rpcReal,
        _identidad = identidad ?? PushNativa.identidadPush,
        _instalacion = instalacion ?? PushNativa.instalacionId,
        _permiso = permiso ?? PushNativa.permisoCanalStaff,
        _gms = gms ?? PushNativa.gmsDisponible;

  /// G-INT-06: la pareja (instalación, token) que el
  /// servidor YA confirmó registrada en este proceso. La
  /// rotación de FCM solo deja el token nuevo en las
  /// prefs nativas (onNewToken no avisa a Dart) y el
  /// registro solo corría al arrancar o al loguearse: un
  /// arranque sin red o una rotación con la app viva no
  /// se registraban hasta matar y relanzar el proceso.
  /// Con esta marca, la vuelta a primer plano reintenta
  /// SOLO si el token vigente no consta registrado.
  static String? _registradoInstalacion;
  static String? _registradoToken;

  /// Registra (o refresca) el token de ESTA instalación
  /// con la sesión vigente del staff: recoge identidad,
  /// permiso efectivo del canal y censo GMS, y llama a
  /// la RPC. Sin GMS la instalación se registra SIN
  /// token (el censo es el dato): G-INT-06 — antes se
  /// enviaba el token guardado aunque el censo dijera
  /// sin-GMS, y un aparato que perdía GMS reenviaba su
  /// token muerto junto a p_gms_disponible: false. De
  /// paso fija el usuario de Crashlytics con el
  /// installation_id (sin PII). True solo si el servidor
  /// confirmó {ok:true}.
  Future<bool> registrarSesion() async {
    try {
      final identidad = await _identidad();
      if (identidad == null) return false;
      return await _registrarConIdentidad(identidad);
    } catch (_) {
      // RPC aún no desplegada (PGRST202), red caída o
      // canal nativo ausente: el push nunca rompe el
      // arranque ni el login.
      return false;
    }
  }

  /// El registro con la identidad YA recogida (A10-10·b):
  /// reintentarRegistroSiPendiente la reutiliza en vez de
  /// volver a pedir identidad y GMS al nativo.
  Future<bool> _registrarConIdentidad(IdentidadPush identidad,
      {bool? gmsConocido}) async {
    try {
      // Crashlytics: el usuario es la instalación,
      // jamás un dato de la cuenta del staff.
      await CrashReport.fijarUsuario(identidad.installationId);
      final permiso = await _permiso();
      final gms = gmsConocido ?? await _gms();
      final tokenEfectivo = gms ? identidad.token : null;
      final resp = await _rpc('registrar_token_push_staff', {
        'p_installation_id': identidad.installationId,
        'p_token': tokenEfectivo,
        'p_plataforma': 'android',
        // El contrato conserva el valor anterior si
        // llega null: solo se envía lo comprobado.
        'p_permiso_canal_staff': permiso,
        'p_gms_disponible': gms,
      });
      final ok = resp is Map && resp['ok'] == true;
      if (ok) {
        _registradoInstalacion = identidad.installationId;
        _registradoToken = tokenEfectivo;
      }
      return ok;
    } catch (_) {
      // RPC aún no desplegada (PGRST202), red caída o
      // canal nativo ausente: el push nunca rompe el
      // arranque ni el login.
      return false;
    }
  }

  /// G-INT-06: reintento del registro al volver a primer
  /// plano — registra solo si la pareja (instalación,
  /// token efectivo) vigente NO consta ya confirmada por
  /// el servidor en este proceso. Si ya consta, devuelve
  /// true sin tocar la red.
  Future<bool> reintentarRegistroSiPendiente() async {
    try {
      final identidad = await _identidad();
      if (identidad == null) return false;
      final gms = await _gms();
      final tokenEfectivo = gms ? identidad.token : null;
      if (_registradoInstalacion == identidad.installationId &&
          _registradoToken == tokenEfectivo) {
        return true;
      }
      return await _registrarConIdentidad(identidad, gmsConocido: gms);
    } catch (_) {
      return false;
    }
  }

  /// Desvincula el token de la sesión que sale (el token
  /// NO se borra ni se invalida en FCM: queda listo para
  /// re-asociarse a la siguiente cuenta del teléfono).
  /// Pensado para el logout: su fallo jamás bloquea el
  /// cierre — devuelve false y ya.
  /// G-INT-06: solo necesita el installation_id y lo lee
  /// por el método nativo directo, SIN pedir el token a
  /// FCM (sin GMS esa petición podía no completar nunca
  /// y el cierre pagaba el timeout de 4 s entero,
  /// dejando la cuenta vinculada en el servidor).
  Future<bool> desvincularSesion() async {
    // F1F-20: la desvinculación limpia las marcas de
    // registro de ESTE proceso — si no, el reintento de
    // primer plano podía dar por registrada una
    // instalación ya desvinculada.
    _registradoInstalacion = null;
    _registradoToken = null;
    try {
      final instalacion = await _instalacion();
      if (instalacion == null || instalacion.isEmpty) {
        return false;
      }
      final resp = await _rpc('desvincular_token_push_staff', {
        'p_installation_id': instalacion,
      });
      return resp is Map && resp['ok'] == true;
    } catch (_) {
      return false;
    }
  }
}
