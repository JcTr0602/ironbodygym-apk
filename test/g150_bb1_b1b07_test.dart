// 1.50 B1b-07: «Hoy en sala» sin tarjeta de ceros y tras el pendiente.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/dashboard.dart').readAsStringSync();

  test('en vacío el bloque se suprime y «Nadie» desapareció', () {
    final ini = s.indexOf('Widget _bloqueHoyEnSala()');
    final bloque = s.substring(ini, s.indexOf('Widget build(', ini));
    expect(bloque, contains('SizedBox.shrink()'));
    expect(bloque, isNot(contains("'Nadie'")));
    expect(s, contains('bool get _haySala'));
  });

  test('en la vista con cifras, la sala va tras «Mi pendiente»', () {
    final ent = s.substring(s.indexOf('Widget _buildEntrenador()'));
    final iPend = ent.indexOf("'Mi pendiente a entregar'");
    final iSala = ent.indexOf("_bloqueHoyEnSala(),", iPend);
    expect(iPend, greaterThan(0));
    expect(iSala, greaterThan(iPend));
  });
}
