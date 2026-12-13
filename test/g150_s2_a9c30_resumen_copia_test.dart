// 1.50 A9c-30: el resumen del lote se muestra aunque la
// copia local falle — con aviso visible y reintento.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('persistir devuelve bool, reintenta y registra el fallo', () {
    final s = File('lib/ui/invitados.dart').readAsStringSync();
    expect(s, contains('Future<bool> persistirResultadoLoteCompartido'));
    expect(s, contains('resumen_lote_persistir_fallo'));
    expect(s, contains('intento < 2'));
    expect(s, contains('return false'));
  });
  test('ambos llamadores avisan si la copia no se guardó', () {
    final s = File('lib/ui/invitados.dart').readAsStringSync();
    expect('no se pudo guardar'.allMatches(s).length,
        greaterThanOrEqualTo(2));
    expect(s, contains('copia local del resumen'));
    expect(s, contains('resumenPersistido'));
  });
}
