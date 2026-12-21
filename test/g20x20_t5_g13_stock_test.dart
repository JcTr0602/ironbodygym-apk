// 20×20 TRAMO 5 · Grupo 13 (stock-e-inventario): pin del
// lector tolerante del flag activo (m014-02) — el parser
// que decide qué productos están activos para vender.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/suplementos.dart';

void main() {
  group('T5·G13 flag activo tolerante (m014-02)', () {
    test('todas las formas vivas del 1 son activo', () {
      expect(idToleranteSuplemento(1), 1);
      expect(idToleranteSuplemento(1.0), 1);
      expect(idToleranteSuplemento(true), 1);
      expect(idToleranteSuplemento('1'), 1);
    });
    test('el 0 en cualquier forma es inactivo', () {
      expect(idToleranteSuplemento(0), 0);
      expect(idToleranteSuplemento(0.0), 0);
      expect(idToleranteSuplemento(false), 0);
      expect(idToleranteSuplemento('0'), 0);
    });
    test('lo ausente o ilegible no inventa un activo', () {
      expect(idToleranteSuplemento(null), isNull);
      expect(idToleranteSuplemento('si'), isNull);
    });
  });
}
