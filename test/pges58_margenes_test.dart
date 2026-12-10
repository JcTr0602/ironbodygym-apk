import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/reporte_margenes.dart';

void main() {
  group('P-GES-58 margenSuplementoUsd: «sin dato» no es cero', () {
    test('sin costo no hay margen ni % (no se inventa 100 %)', () {
      final m = margenSuplementoUsd(
          s: {'precio_oficial': 10, 'moneda': 'USD', 'stock': 3});
      expect(m.margenUnitario, isNull);
      expect(m.pct, isNull);
    });
    test('sin precio no hay margen', () {
      final m = margenSuplementoUsd(
          s: {'costo': 5, 'moneda': 'USD', 'stock': 3});
      expect(m.margenUnitario, isNull);
      expect(m.pct, isNull);
    });
    test('margen cero es cero, no negativo: pct 0 s/ venta', () {
      final m = margenSuplementoUsd(s: {
        'precio_oficial': 10,
        'costo': 10,
        'moneda': 'USD',
        'stock': 2,
      });
      expect(m.margenUnitario, 0);
      expect(m.pct, 0);
    });
    test('el % es sobre el precio de venta (G05-2)', () {
      final m = margenSuplementoUsd(s: {
        'precio_oficial': 1500,
        'costo': 1000,
        'moneda': 'USD',
        'stock': 1,
      });
      expect(m.pct, closeTo(33.33, 0.01));
    });
    test('CUP sin tasa válida: sin margen (no mezcla monedas)', () {
      final m = margenSuplementoUsd(
          s: {'precio_oficial': 3000, 'costo': 5, 'stock': 1},
          tasaUsd: null);
      expect(m.margenUnitario, isNull);
    });
  });
}
