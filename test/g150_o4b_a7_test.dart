/// Tests dirigidos de la oleada 4B-A7 de Gestión 1.50
/// (piezas OBVIA del punto A7). Cada grupo nombra su pieza.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/home.dart';

void main() {
  group('A7a-13 · fuenteAislada (home)', () {
    test('una fuente buena devuelve su valor', () async {
      final v = await fuenteAislada(Future<int>.value(42), 'prueba');
      expect(v, 42);
    });

    test('una fuente que lanza llega como null, sin propagar', () async {
      final v = await fuenteAislada<int>(
          Future<int>.error(StateError('caída')), 'prueba');
      expect(v, isNull);
    });

    test('el aislamiento es por fuente: la caída no toca a las demás',
        () async {
      final res = await Future.wait([
        fuenteAislada(Future<int>.value(1), 'a'),
        fuenteAislada<int>(Future<int>.error('x'), 'b'),
        fuenteAislada(Future<int>.value(3), 'c'),
      ]);
      expect(res, [1, null, 3]);
    });
  });
}
