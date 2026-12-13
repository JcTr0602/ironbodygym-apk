// 1.50 · F-2: la comparativa mensual usa UN predicado de
// exclusión para la suma y para el conteo — un pago de
// cuenta de prueba ya no infla «Mensualidades».
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/comparativa_mensual.dart';

void main() {
  group('F-2 · pagoFueraDeComparativa', () {
    final casas = {10};
    final prueba = {238, 239, 241};
    final sinCola = <int>{};

    test('un pago normal cuenta', () {
      expect(
          pagoFueraDeComparativa(
              {'cliente_id': 55, 'metodo': 'efectivo', 'monto': 4000},
              casas,
              sinCola,
              prueba),
          isFalse);
    });

    test('un pago de cuenta de prueba queda FUERA', () {
      expect(
          pagoFueraDeComparativa(
              {'cliente_id': 238, 'metodo': 'efectivo', 'monto': 4000},
              casas,
              sinCola,
              prueba),
          isTrue);
      // También con el id como texto (espejo).
      expect(
          pagoFueraDeComparativa(
              {'cliente_id': '239', 'metodo': 'efectivo'},
              casas,
              sinCola,
              prueba),
          isTrue);
    });

    test('las exclusiones de siempre siguen: cortesía y Casa', () {
      expect(
          pagoFueraDeComparativa(
              {'cliente_id': 55, 'metodo': 'cortesia'},
              casas,
              sinCola,
              prueba),
          isTrue);
      expect(
          pagoFueraDeComparativa(
              {'cliente_id': 10, 'metodo': 'efectivo'},
              casas,
              sinCola,
              prueba),
          isTrue);
      expect(
          pagoFueraDeComparativa(
              {'cliente_id': 55, 'metodo': 'efectivo', 'casa': 1},
              casas,
              sinCola,
              prueba),
          isTrue);
    });
  });
}
