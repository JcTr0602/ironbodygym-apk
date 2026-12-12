// Crashlytics (debate Firebase): el puente Dart→Kotlin
// hacia Firebase Crashlytics NATIVO (sin plugin Flutter
// de Firebase, como el resto del frente), espejo del de
// Clientes. Los errores del framework y de la plataforma
// que ya alimentan el registro local de la casa (AppLog)
// se reenvían también por aquí — SIEMPRE saneados antes
// de cruzar el canal: ningún teléfono, correo, JWT ni
// carnet viaja a Crashlytics, y el identificador de
// usuario jamás es un dato personal (el installation_id,
// lo fija el registro push del staff).
import 'package:flutter/services.dart';

class CrashReport {
  static const _canal = MethodChannel('ironbody_gym/crash');

  /// Sanea un texto antes de enviarlo a Crashlytics:
  /// JWT, correos, tokens de query, Bearer, carnets
  /// (11 dígitos) y teléfonos cubanos en TODAS sus formas
  /// se enmascaran. El orden importa: el JWT y el correo
  /// primero (sus dígitos no deben leerse como
  /// carnet/teléfono) y el carnet antes que el teléfono
  /// internacional (un carnet que empieza por 53 no es un
  /// teléfono de 10 dígitos).
  /// G-INT-04: la versión anterior dejaba pasar el
  /// teléfono con prefijo de país pegado (5358191577,
  /// +53…, wa.me/53… — la forma que la PROPIA app genera
  /// en normalizarTelefonoWaMe), los móviles locales que
  /// empiezan por 6 (válidos según validarTelefono), los
  /// tokens opacos (no-JWT) en parámetros de query y la
  /// cola de un Bearer con caracteres base64 (+, /, =).
  // Cadena 1.49 (reparación de cierre): A10-06·a dejó estas
  // constantes autorreferenciadas (`_reJwt = _reJwt`), lo que
  // rompía sanitizarParaCrash al primer uso y dejaba los
  // reportes sin sanear. Se restauran los patrones exactos de
  // la 1.48 (donde vivían inline en la función).
  static final RegExp _reJwt = RegExp(r'eyJ[\w-]+\.[\w-]+\.[\w-]+');
  static final RegExp _reCorreo = RegExp(r'[\w.+-]+@[\w-]+\.[\w.]+');
  static final RegExp _reTokenQuery = RegExp(r'((?:apikey|access_token|token)=)[^\s&]+', caseSensitive: false);
  static final RegExp _reBearerCrash = RegExp(r'bearer\s+[\w.+\-/=]+', caseSensitive: false);
  static final RegExp _reCarnet = RegExp(r'\b\d{11}\b');
  static final RegExp _reTelIntl = RegExp(r'(?:\+53|\b53)[\s-]?\d{4}[\s-]?\d{4}');
  static final RegExp _reTelSep = RegExp(r'\b[56]\d{3}[\s-]\d{4}\b');
  static final RegExp _reTelLocal = RegExp(r'\b[56]\d{7}\b');
  static String sanitizarParaCrash(String texto) {
    var t = texto;
    t = t.replaceAll(
        _reJwt, '[jwt]');
    t = t.replaceAll(
        _reCorreo, '[correo]');
    // Tokens en parámetros de query (apikey=, access_token=,
    // token=): un JWT ahí ya quedó enmascarado arriba; esto
    // caza el token OPACO, que no tiene otra red.
    t = t.replaceAllMapped(
        _reTokenQuery,
        (m) => '${m[1]}[token]');
    // Bearer con el alfabeto base64 COMPLETO (+, /, =):
    // con la clase anterior la máscara se cortaba en el
    // primer carácter fuera de [\w.-] y la cola del token
    // viajaba en claro.
    t = t.replaceAll(
        _reBearerCrash,
        'Bearer [token]');
    t = t.replaceAll(_reCarnet, '[carnet]');
    // Teléfono internacional: 53 (con + opcional y
    // separador opcional) + los 8 dígitos, con separador
    // intermedio opcional (53 5819 1577). La alternancia
    // consume el '+' cuando va pegado (si no, quedaría un
    // '+' suelto junto a la máscara).
    t = t.replaceAll(
        _reTelIntl,
        '[telefono]');
    // Móvil local CON separador tras el cuarto dígito y
    // sin prefijo de país (5819 1577 / 5819-1577): la
    // forma que una persona escribe a mano en un mensaje
    // de error. Yunque 1.40 (S-1): sin esta regla viajaba
    // en claro a Crashlytics.
    t = t.replaceAll(
        _reTelSep, '[telefono]');
    // Móvil local: 8 dígitos empezando por 5 o por 6.
    t = t.replaceAll(_reTelLocal, '[telefono]');
    return t;
  }

  /// Reenvía un error a Crashlytics por el canal nativo.
  /// Nunca lanza: un fallo del puente no puede tumbar
  /// el manejador de errores que lo invoca.
  static Future<void> reportar(
    String origen,
    Object error,
    StackTrace? pila,
  ) async {
    try {
      await _canal.invokeMethod('registrarError', {
        'origen': origen,
        'mensaje': sanitizarParaCrash(error.toString()),
        'pila': pila == null
            ? ''
            : sanitizarParaCrash(pila.toString()),
      });
    } catch (_) {
      // Tragado a propósito (ver cabecera).
    }
  }

  /// Fija el identificador de usuario de Crashlytics.
  /// SOLO valores sin PII: el installation_id (lo
  /// invoca el registro push tras el login). Nunca un
  /// nombre, teléfono, correo ni el uid de la sesión.
  static Future<void> fijarUsuario(String idSeguro) async {
    try {
      await _canal.invokeMethod('fijarUsuario', {'id': idSeguro});
    } catch (_) {}
  }
}
