// 1.50 A8c-28: idToleranteSuplemento lee ids/flags del
// espejo en cualquier forma (int, double, texto, bool) sin
// lanzar; el entero normal se lee idéntico.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/suplementos.dart';

void main() {
  test('formas toleradas', () {
    expect(idToleranteSuplemento(7), 7);
    expect(idToleranteSuplemento(7.9), 7);
    expect(idToleranteSuplemento(' 12 '), 12);
    expect(idToleranteSuplemento(true), 1);
    expect(idToleranteSuplemento(false), 0);
    expect(idToleranteSuplemento(null), isNull);
    expect(idToleranteSuplemento('abc'), isNull);
  });

  test('semántica de flags conservada', () {
    // activo == 1
    expect(idToleranteSuplemento(1) == 1, isTrue);
    expect(idToleranteSuplemento(true) == 1, isTrue);
    expect(idToleranteSuplemento(0) == 1, isFalse);
    // activa != 0 (null cuenta como activa, como antes)
    expect(idToleranteSuplemento(null) != 0, isTrue);
    expect(idToleranteSuplemento(0) != 0, isFalse);
  });
}
