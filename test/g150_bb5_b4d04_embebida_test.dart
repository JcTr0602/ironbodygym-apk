/// 1.50 (B4d-04) — test de criterio: el periodo corto va sin
/// icono con la etiqueta «500» y la × del buscador depende
/// del controlador (inmediata), no del estado tras debounce.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('actividad: periodo corto sin icono + × inmediata', () {
    final s = File('lib/ui/actividad.dart').readAsStringSync();
    expect(s.contains("return '500';"), isTrue);
    expect(s.contains('valueListenable: _busquedaCtrl'), isTrue);
    expect(s.contains('1.50 (B4d-04): la variante corta va SIN icono'),
        isTrue);
  });
}
