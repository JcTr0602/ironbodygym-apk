/// 1.50 (B4c-08) — test de criterio: las acciones de la fila
/// de foto van etiquetadas bajo los metadatos y el despliegue
/// de versiones solo existe con más de una variante.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cola: acciones etiquetadas en la fila de foto', () {
    final s = File('lib/ui/cola.dart').readAsStringSync();
    expect(s.contains('foto-grupo-reintentar-'), isTrue);
    expect(s.contains('if (g.variantes.length > 1)'), isTrue);
    expect(s.contains('1.50 (B4c-08, MATIZADA)'), isTrue);
  });
}
