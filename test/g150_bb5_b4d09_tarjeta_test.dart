/// 1.50 (B4d-09) — test de criterio: la fila de actividad va
/// envuelta en Tarjeta y la cabecera pegajosa separa solo
/// con borde, sin sombra.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('actividad: fila en Tarjeta + sticky sin sombra', () {
    final s = File('lib/ui/actividad.dart').readAsStringSync();
    expect(s.contains('1.50 (B4d-09, MATIZADA)'), isTrue);
    expect(
        s.contains(
            'boxShadow: overlapsContent ? AppElevacion.sombra(context, 1) : null'),
        isFalse);
  });
}
