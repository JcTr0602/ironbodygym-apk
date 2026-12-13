/// 1.50 (B4c-04) — test de criterio (MATIZADA): solo el matiz
/// menor se construye — la etiqueta del panel pasa a
/// «Pendientes» a una línea. El conflicto de los grupos en
/// cero queda para Jc con captura (no se toca el panel fijo).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cola: etiqueta Pendientes a una línea en el panel', () {
    final s = File('lib/ui/cola.dart').readAsStringSync();
    expect(s.contains("'Pendientes', esperando"), isTrue);
    expect(s.contains("'Esperando conexión', esperando"), isFalse);
  });
}
