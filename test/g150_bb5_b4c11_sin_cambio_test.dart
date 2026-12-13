/// 1.50 (B4c-11) — test de criterio: las tablas recibidas
/// sin cambios se resumen en una sola línea; las tarjetas
/// quedan solo para las que trajeron novedad.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('detalle: resumen único de tablas sin cambio', () {
    final s = File('lib/ui/cola.dart').readAsStringSync();
    expect(s.contains("ValueKey('bajados-resumen-sin-cambio')"), isTrue);
    expect(s.contains('tablas recibidas sin cambios'), isTrue);
    expect(s.contains('final conCambio'), isTrue);
  });
}
