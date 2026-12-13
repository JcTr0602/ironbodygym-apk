// 1.50 (A3c-18): frontera de tipos de pago — días ≤0 caen
// a 30 como el nulo; monto 0 permitido (gratuito);
// negativos rechazados (quedan marcados para el filtro).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/tipos_pago.dart';

void main() {
  group('A3c-18 · TipoPago.desdeJson', () {
    TipoPago de(Map<String, dynamic> j) => TipoPago.desdeJson({
          'id': 'x',
          'nombre': 'X',
          'monto': 1000,
          'dias': 30,
          ...j,
        });

    test('días 0 y negativos caen a 30, como el nulo', () {
      expect(de({'dias': 0}).dias, 30);
      expect(de({'dias': -15}).dias, 30);
      expect(de({'dias': null}).dias, 30);
      expect(de({'dias': 'abc'}).dias, 30);
    });

    test('días válidos se conservan', () {
      expect(de({'dias': 7}).dias, 7);
      expect(de({'dias': '15'}).dias, 15);
    });

    test('monto 0 permitido (tipo gratuito)', () {
      expect(de({'monto': 0}).monto, 0);
    });

    test('monto negativo no se disfraza: queda <0 para el rechazo', () {
      expect(de({'monto': -500}).monto, -500);
    });
  });
}
