// 1.50 · A6c-39 — El catch de la marca compartida en
// _setFelicitado registra en AppLog y avisa: fuera el
// catch (_) {} mudo.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/cumpleanos.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _setFelicitado');
  final f = src.substring(ini, ini + 2600);

  test('la marca compartida loguea y avisa en error', () {
    expect(f, contains("AppLog.error('cumpleanos', 'marca_compartida_fallo'"));
    expect(f, contains('avisar a la bandeja de WhatsApp.'));
    expect(f, isNot(contains('catch (_) {}')));
  });
}
