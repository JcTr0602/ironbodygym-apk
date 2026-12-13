// 1.50 (A3b-22): cajón separado para métodos desconocidos
// — no se suman a efectivo, quedan visibles y
// reconciliables en su propia clave.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart';

void main() {
  group('A3b-22 · CajonesMetodoPago', () {
    test('lo desconocido va a su cajón, no a efectivo', () {
      final c = CajonesMetodoPago();
      c.sumar('efectivo', 100);
      c.sumar('transferencia', 200);
      c.sumar('tarjeta', 300);
      c.sumar('zelle', 50);
      expect(c.efectivo, 100);
      expect(c.transferencia, 200);
      expect(c.sinMetodoValido, 350);
    });

    test('legado sin método = efectivo; cortesía/promo no suma', () {
      final c = CajonesMetodoPago();
      c.sumar(null, 10);
      c.sumar('', 20);
      c.sumar('cortesia', 999);
      c.sumar('promo', 999);
      expect(c.efectivo, 30);
      expect(c.sinMetodoValido, 0);
    });

    test('transferencia con texto libre clasifica por contenido', () {
      final c = CajonesMetodoPago();
      c.sumar('Transferencia bancaria', 70);
      expect(c.transferencia, 70);
    });
  });
}
