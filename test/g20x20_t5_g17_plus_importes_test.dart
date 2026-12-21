// 20×20 TRAMO 5 · Grupo 17 (plus-importes): la puerta
// de la venta Plus no dice «Activa» sin precio fijado
// (M01-14).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque2_resto.dart';

void main() {
  group('T5·G17 textoEstadoVentaPlus (M01-14)', () {
    test('apagada manda sobre todo', () {
      expect(
          textoEstadoVentaPlus({
            'plus_venta_activa': false,
            'precio_app_plus': 1000,
          }),
          'Venta apagada');
    });
    test('activa sin precio: lo dice, no presume', () {
      expect(textoEstadoVentaPlus({}), 'Activa · Precio sin fijar');
      expect(
          textoEstadoVentaPlus({'precio_app_plus': 0}),
          'Activa · Precio sin fijar');
      expect(
          textoEstadoVentaPlus({'precio_app_plus': 'mil'}),
          'Activa · Precio sin fijar');
    });
    test('activa con precio y métodos: el resumen de siempre', () {
      expect(
          textoEstadoVentaPlus({'precio_app_plus': 1000}),
          'Activa · Transferencia');
      expect(
          textoEstadoVentaPlus({
            'precio_app_plus': '1500',
            'plus_venta_cripto': true,
          }),
          'Activa · Transferencia y Cripto');
    });
    test('activa con precio pero sin métodos: también se dice', () {
      expect(
          textoEstadoVentaPlus({
            'precio_app_plus': 1000,
            'plus_venta_transferencia': false,
          }),
          'Activa · Sin métodos activos');
    });
  });
}
