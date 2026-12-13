/// 1.50 (B4c-12) — test de criterio: el bloque de bloqueadas
/// del pliegue renderiza con _filaFallidaOp (la fila rica de
/// «Qué falló») y se conserva la guarda bloqueadasYaNombradas.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cola: bloqueadas del pliegue con _filaFallidaOp', () {
    final s = File('lib/ui/cola.dart').readAsStringSync();
    expect(s.contains('_filaFallidaOp(context, b)'), isTrue);
    expect(s.contains('!bloqueadasYaNombradas'), isTrue);
    expect(s.contains('1.50 (B4c-12)'), isTrue);
  });
}
