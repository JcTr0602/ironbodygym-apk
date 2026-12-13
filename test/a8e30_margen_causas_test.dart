// 1.50 A8e-30: margenSuplementoUsd — el precio convertible
// ausente queda null (no un 0 inventado) y la causa de
// exclusión se nombra: sin_precio / sin_tasa / sin_costo.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/reporte_margenes.dart';

void main() {
  test('CUP sin tasa: precioUsd null y causa sin_tasa', () {
    final m = margenSuplementoUsd(s: {
      'precio_oficial': 5000,
      'costo': 10,
      'stock': 3,
      'moneda': 'CUP',
    });
    expect(m.precioUsd, isNull);
    expect(m.causaSinMargen, 'sin_tasa');
  });

  test('precio 0 en USD: causa sin_precio, precioUsd null', () {
    final m = margenSuplementoUsd(s: {
      'precio_oficial': 0,
      'costo': 10,
      'stock': 3,
      'moneda': 'USD',
    });
    expect(m.precioUsd, isNull);
    expect(m.causaSinMargen, 'sin_precio');
  });

  test('sin costo válido: causa sin_costo y precio presente',
      () {
    final m = margenSuplementoUsd(s: {
      'precio_oficial': 25,
      'costo': 0,
      'stock': 3,
      'moneda': 'USD',
    });
    expect(m.precioUsd, 25);
    expect(m.causaSinMargen, 'sin_costo');
    expect(m.margenUnitario, isNull);
  });

  test('con todo válido: sin causa y con margen', () {
    final m = margenSuplementoUsd(s: {
      'precio_oficial': 25,
      'costo': 10,
      'stock': 3,
      'moneda': 'USD',
    });
    expect(m.causaSinMargen, isNull);
    expect(m.margenUnitario, 15);
  });
}
