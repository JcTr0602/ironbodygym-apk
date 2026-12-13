/// 1.50 (B4c-10) — test de criterio: las tarjetas del
/// DetalleSync van con elevation 0 + radio 20 y las cifras de
/// bajados en columna fija tabular en ambas gramáticas.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('detalle sync: forma de tarjeta única + cifras tabulares', () {
    final s = File('lib/ui/cola.dart').readAsStringSync();
    expect('elevation: 0'.allMatches(s).length, greaterThanOrEqualTo(4));
    expect(s.contains('FontFeature.tabularFigures'), isTrue);
    expect(s.contains('width: 120'), isTrue);
  });
}
