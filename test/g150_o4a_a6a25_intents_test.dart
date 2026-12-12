// 1.50 · A6a-25 — los intents externos de la ficha (contactos,
// WhatsApp, llamada) capturan las excepciones de plataforma,
// no solo el resultado false.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();

  String flujo(String desde, String hasta) {
    final i = src.indexOf(desde);
    return src.substring(i, src.indexOf(hasta, i));
  }

  test('_elegirDeContactos envuelve permiso y selector', () {
    final f = flujo('_elegirDeContactos', 'Muestra la foto en grande');
    expect(f, contains("AppLog.error('ficha elegir de contactos (permiso)'"));
    expect(f, contains("AppLog.error('ficha elegir de contactos (selector)'"));
    expect(f, contains('No se pudo abrir los contactos'));
  });

  test('WhatsApp y llamada capturan la excepción de launchUrl', () {
    final wa = flujo('Future<void> _abrirWhatsAppTelefono',
        'Future<void> _llamarTelefonoFicha');
    expect(wa, contains("AppLog.error('ficha abrir WhatsApp teléfono'"));
    expect(wa, contains('ok = false;'));
    final tel = flujo('Future<void> _llamarTelefonoFicha',
        'Future<void> _avisarVencimientoWhatsApp');
    expect(tel, contains("AppLog.error('ficha llamar teléfono'"));
    expect(tel, contains('ok = false;'));
  });
}
