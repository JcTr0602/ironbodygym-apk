/// 1.50 (B4c-06) — test de criterio: «Qué falló · N» con
/// subcabeceras por cubeta y la fila de foto en el contenedor
/// común de la sección.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cola: título con conteo + subcabeceras + contenedor de foto', () {
    final s = File('lib/ui/cola.dart').readAsStringSync();
    // 1.54 Diferencial (a) P-03: la sección de fallos se
    // renombró «Requiere atención · N» (sobre «Por subir»).
    expect(s.contains('Requiere atención ·'), isTrue);
    expect(s.contains('Comprobantes ·'), isTrue);
    expect(s.contains('Fotos de incidencias ·'), isTrue);
    expect(s.contains('1.50 (B4c-06): contenedor común'), isTrue);
  });
}
