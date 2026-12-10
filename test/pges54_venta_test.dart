import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/venta_suplemento.dart';

void main() {
  group('P-GES-54 precioEditadoConvertidoEntreMonedas', () {
    test('USD → CUP multiplica por la tasa', () {
      expect(
          precioEditadoConvertidoEntreMonedas(50,
              de: 'USD', a: 'CUP', tasaUsd: 300),
          15000);
    });
    test('CUP → USD divide por la tasa', () {
      expect(
          precioEditadoConvertidoEntreMonedas(15000,
              de: 'CUP', a: 'USD', tasaUsd: 300),
          50);
    });
    test('misma moneda: la cifra es ella misma', () {
      expect(
          precioEditadoConvertidoEntreMonedas(50,
              de: 'CUP', a: 'CUP', tasaUsd: null),
          50);
    });
    test('sin tasa válida no se inventa conversión', () {
      expect(
          precioEditadoConvertidoEntreMonedas(50,
              de: 'USD', a: 'CUP', tasaUsd: null),
          isNull);
      expect(
          precioEditadoConvertidoEntreMonedas(50,
              de: 'USD', a: 'CUP', tasaUsd: 0),
          isNull);
      expect(
          precioEditadoConvertidoEntreMonedas(50,
              de: 'USD', a: 'CUP', tasaUsd: double.nan),
          isNull);
    });
  });
}
