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
  /// JWT, correos, carnets (11 dígitos) y teléfonos
  /// cubanos (8 dígitos empezando por 5) se enmascaran.
  /// El orden importa: el JWT y el correo primero (sus
  /// dígitos no deben leerse como carnet/teléfono).
  static String sanitizarParaCrash(String texto) {
    var t = texto;
    t = t.replaceAll(
        RegExp(r'eyJ[\w-]+\.[\w-]+\.[\w-]+'), '[jwt]');
    t = t.replaceAll(
        RegExp(r'[\w.+-]+@[\w-]+\.[\w.]+'), '[correo]');
    t = t.replaceAll(RegExp(r'\b\d{11}\b'), '[carnet]');
    t = t.replaceAll(RegExp(r'\b5\d{7}\b'), '[telefono]');
    t = t.replaceAll(
        RegExp(r'bearer\s+[\w.-]+', caseSensitive: false),
        'Bearer [token]');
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
