// 1.50 (A1-04·a): el bucle de 3 intentos del pull registra
// el avance por intento (bitácora + meta durable) SIN
// introducir aborto por falta de progreso.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A1-04·a · avance por intento registrado', () {
    final src = File('lib/sync.dart').readAsStringSync();
    expect(src.contains("AppLog.info('sync', 'pull_intento'"), isTrue);
    expect(src.contains("'diag_pull_intentos'"), isTrue);
    expect(src.contains('avanceIntentos.add'), isTrue);
  });
}
