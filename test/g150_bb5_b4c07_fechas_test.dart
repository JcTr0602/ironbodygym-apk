/// 1.50 (B4c-07) — test de criterio: las filas gemelas de
/// «Qué falló» (comprobante y foto de incidencia) llevan la
/// fecha en el título con el helper de la casa.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cola: fecha en el título de comprobante y foto de incidencia', () {
    final s = File('lib/ui/cola.dart').readAsStringSync();
    expect(s.contains("Text('Comprobante de transferencia · '"), isTrue);
    expect(s.contains("Text('Foto de incidencia · '"), isTrue);
    expect(s.contains("const Text('Comprobante de transferencia')"), isFalse);
    expect(s.contains("const Text('Foto de incidencia')"), isFalse);
  });
}
