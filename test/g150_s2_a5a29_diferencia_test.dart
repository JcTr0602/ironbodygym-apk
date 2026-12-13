// 1.50 A5a-29: diferenciaDeLiquidacion null honesto.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/diferencias_caja.dart';

void main() {
  test('completa: calcula como antes (arrastre no es diferencia)', () {
    expect(
        diferenciaDeLiquidacion({
          'monto_esperado': 1000,
          'monto_entregado': 600,
          'saldo_arrastre': 100,
        }),
        300);
    expect(
        diferenciaDeLiquidacion(
            {'monto_esperado': 500, 'monto_entregado': 500}),
        0);
  });
  test('ausente esperado o entregado: null, no 0 cuadrado', () {
    expect(diferenciaDeLiquidacion({'monto_entregado': 500}), isNull);
    expect(diferenciaDeLiquidacion({'monto_esperado': 500}), isNull);
    expect(diferenciaDeLiquidacion({}), isNull);
    expect(
        diferenciaDeLiquidacion(
            {'monto_esperado': '500', 'monto_entregado': 500}),
        isNull);
  });
}
