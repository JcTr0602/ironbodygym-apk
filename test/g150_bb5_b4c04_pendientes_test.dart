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
    // 1.54 Diferencial (a) P-02: el panel de 4 contadores se
    // retiró entero («fuera el panel de contadores»): ni su
    // etiqueta «Pendientes» ni el método que lo pintaba viven
    // ya en la fuente.
    expect(s.contains("'Pendientes', esperando"), isFalse);
    expect(s.contains('_panelDesenlacesCola'), isFalse);
    expect(s.contains("'Esperando conexión', esperando"), isFalse);
  });
}
