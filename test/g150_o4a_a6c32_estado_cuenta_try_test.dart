// 1.50 · A6c-32 — Estado de cuenta protege launchUrl y
// Clipboard.setData con try/catch, como las pantallas
// hermanas: una excepción ya no mata el callback en
// silencio.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/estado_cuenta.dart').readAsStringSync();

  test('launchUrl y Clipboard van protegidos con log', () {
    expect(src, contains("AppLog.error('estado_cuenta', 'abrir_whatsapp_fallo'"));
    expect(src, contains("AppLog.error('estado_cuenta',\n                              'copiar_fallo'"));
    expect(src, contains('No se pudo copiar el texto'));
  });
}
