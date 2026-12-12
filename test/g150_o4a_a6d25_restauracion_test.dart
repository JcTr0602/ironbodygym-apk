// 1.50 · A6d-25 — El guardado espera el Future de
// restauración del intento antes de generar un uuid nuevo,
// y el fallo de restauración se registra (fuera el catch
// mudo).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/inscribir.dart').readAsStringSync();

  test('la restauración se guarda como Future y se espera', () {
    expect(src, contains('Future<void>? _restauracionIntento;'));
    expect(src,
        contains('_restauracionIntento = _restaurarIntentoInscripcion();'));
    expect(src, contains('await _restauracionIntento;'));
  });

  test('el fallo de restauración se registra', () {
    expect(src, contains("AppLog.error('inscribir', 'restaurar_intento_fallo'"));
  });
}
