import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/comparativa_entrenadores.dart';

/// F3B-45 · Comparativas: barra relativa al líder, período
/// con fechas y delta solo con base.
void main() {
  group('F3B-45', () {
    test('fracción del líder', () {
      expect(fraccionDelLider(100, 100), 1);
      expect(fraccionDelLider(50, 100), 0.5);
      expect(fraccionDelLider(0, 100), 0);
      expect(fraccionDelLider(10, 0), 0);
    });

    test('delta solo con base anterior y cambio no cero', () {
      expect(textoDeltaComparativa(1500, 1000),
          '+500 CUP vs mes anterior');
      expect(textoDeltaComparativa(800, 1000),
          '−200 CUP vs mes anterior');
      expect(textoDeltaComparativa(1000, 1000), isNull);
      expect(textoDeltaComparativa(1000, null), isNull);
      expect(textoDeltaComparativa(1000, 0), isNull);
    });

    test('período con fechas explícitas (mes de 31 y febrero)', () {
      expect(rangoPeriodoComparativa(DateTime(2026, 12)),
          '1 de diciembre – 31 de diciembre de 2026');
      expect(rangoPeriodoComparativa(DateTime(2027, 2)),
          '1 de febrero – 28 de febrero de 2027');
    });
  });
}
