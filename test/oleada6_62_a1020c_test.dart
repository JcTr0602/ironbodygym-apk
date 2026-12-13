/// Oleada 6-2 · A10-20·c — fechaInicialPickerFin clampa la
/// inicial del segundo picker a firstDate.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/actividad.dart';

void main() {
  test('A10-20·c · fin guardado anterior a ini se clampa', () {
    final ini = DateTime(2026, 12, 10);
    expect(fechaInicialPickerFin(ini, DateTime(2026, 12, 1), DateTime(2026, 12, 13)), ini);
    expect(fechaInicialPickerFin(ini, DateTime(2026, 12, 12), DateTime(2026, 12, 13)),
        DateTime(2026, 12, 12));
    expect(fechaInicialPickerFin(ini, null, DateTime(2026, 12, 13)),
        DateTime(2026, 12, 13));
  });
}
