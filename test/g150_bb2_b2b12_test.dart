// 1.50 B2b-12: «Registrar medición» siempre visible con
// permiso y Plan Nutricional al final con Tarjeta.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/pestana_progreso.dart').readAsStringSync();

  test('el botón ya no exige mediciones previas', () {
    expect(s, isNot(contains('if (_mediciones.isNotEmpty &&\n              (PermisosEntrenador().canRecordMeasurements')));
    final i = s.indexOf("label: const Text('Registrar medición')");
    expect(s.substring(i - 500, i),
        contains('if (PermisosEntrenador().canRecordMeasurements ||'));
  });

  test('el Plan va tras las mediciones y con Tarjeta de la casa', () {
    final iMetricas = s.indexOf('for (final w in _bloqueMetricas())');
    final iPlan = s.indexOf("Text('Plan Nutricional'");
    expect(iPlan, greaterThan(iMetricas));
    expect(s, isNot(contains('() => Card(')));
    expect(s.substring(iPlan - 900, iPlan), contains('Tarjeta('));
  });
}
