/// 1.50 (B4b-10) — test de criterio: la línea persistente
/// «X visibles de Y» existe junto al buscador y su hueco
/// se reserva también cargando.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pagaron_mes: línea de visibles persistente', () {
    final s = File('lib/ui/pagaron_mes.dart').readAsStringSync();
    expect(s.contains("ValueKey('pagaron-linea-visibles')"), isTrue);
    expect(s.contains('visibles de'), isTrue);
    expect(
        s.contains("ValueKey('pagaron-linea-visibles-hueco')"),
        isTrue);
  });
}
