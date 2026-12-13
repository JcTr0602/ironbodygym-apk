// 1.50 A8c-18: la regla de precio visible que usa el
// catálogo compartido — oficial 0 con legacy > 0 enseña el
// legacy (antes el compartir recalculaba y decía «Consultar
// precio» mientras la tarjeta mostraba precio).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/suplementos.dart';

void main() {
  test('oficial 0 + legacy 500 → precio visible 500', () {
    final v = precioVisibleSuplemento(
        {'precio_oficial': 0, 'precio': 500, 'moneda': 'CUP'});
    expect(v.precio, 500.0);
    expect(textoPrecioVisibleSuplemento(
        {'precio_oficial': 0, 'precio': 500, 'moneda': 'CUP'}),
        isNot('Consultar precio'));
  });

  test('sin oficial ni legacy → sin precio', () {
    final v = precioVisibleSuplemento({'moneda': 'CUP'});
    expect(v.precio, isNull);
  });

  test('oficial > 0 manda sobre el legacy', () {
    final v = precioVisibleSuplemento(
        {'precio_oficial': 700, 'precio': 500, 'moneda': 'CUP'});
    expect(v.precio, 700.0);
  });
}
