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

  /// Vuelca el «suena» de una familia al gobierno
  /// nativo (en Gestión, la familia «staff»).
  static Future<void> fijarSuenaFamilia(
      String familia, bool suena) async {
    try {
      await _canal.invokeMethod(
          'fijarSuenaFamilia', {'familia': familia, 'suena': suena});
    } catch (_) {}
  }

  /// ¿El push ya entregó ESTA clave exacta
  /// (<tipo>_<id>_rev_<revision>)?
  static Future<bool> pushYaEntregado(String clave) async {
    try {
      final r = await _canal
          .invokeMethod('pushYaEntregado', {'clave': clave});
      return r == true;
    } catch (_) {
      return false;
    }
  }

  /// Marca una entidad como vista en la app: el
  /// servicio de FCM no la repintará (una revisión nueva
  /// sí se pinta: es contenido nuevo).
  static Future<void> marcarPushVistaDeEntidad(
      String tipo, String id) async {
    try {
      await _canal.invokeMethod(
          'marcarPushVista', {'tipo': tipo, 'id': id});
    } catch (_) {}
  }

  /// La ruta del push que abrió la app (se consume una
  /// vez en el nativo: leerla la borra).
  static Future<String?> rutaNotificacionPendiente() async {
    try {
      final r = await _canal.invokeMethod('rutaNotificacionPendiente');
      final s = r?.toString() ?? '';
      return s.isEmpty ? null : s;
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
  return Supabase.instance.client.rpc(funcion, params: params);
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
      // Crashlytics: el usuario es la instalación,
      // jamás un dato de la cuenta del staff.
      await CrashReport.fijarUsuario(identidad.installationId);
      final permiso = await _permiso();
      final gms = await _gms();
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
      return registrarSesion();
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
