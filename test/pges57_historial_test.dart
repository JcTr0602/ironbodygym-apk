import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/historial_ventas.dart';

void main() {
  group('P-GES-57 ventaHistorialProtegida', () {
    final venta = <String, dynamic>{
      'cliente_id': 7,
      'comprador_nombre': 'Ana',
    };
    test('dueño: nunca protegida', () {
      expect(ventaHistorialProtegida(venta, const {}, esDueno: true),
          isFalse);
    });
    test('cliente fuera del mapa: el no-dueño falla cerrado', () {
      expect(ventaHistorialProtegida(venta, const {}, esDueno: false),
          isTrue);
    });
    test('cliente en el mapa sin marca: visible', () {
      expect(
          ventaHistorialProtegida(venta, {
            7: {'protegido': 0}
          }, esDueno: false),
          isFalse);
    });
    test('cliente en el mapa protegido: oculta', () {
      expect(
          ventaHistorialProtegida(venta, {
            7: {'protegido': 1}
          }, esDueno: false),
          isTrue);
    });
    test('la marca de la propia venta manda sobre el mapa', () {
      expect(
          ventaHistorialProtegida(
              {'cliente_id': 7, 'protegido': 1},
              {
                7: {'protegido': 0}
              },
              esDueno: false),
          isTrue);
    });
    test('venta sin cliente: no es protegida', () {
      expect(
          ventaHistorialProtegida(
              {'comprador_nombre': 'Externo'}, const {},
              esDueno: false),
          isFalse);
    });
  });

  group('P-GES-57 nombreVendedorVentaSuplemento sin fugas', () {
    test('sin nombre no cae al telegram id ni a «?»', () {
      final n = nombreVendedorVentaSuplemento(
          {'vendedor_id': 123456, 'vendedor_nombre': ''});
      expect(n, 'Vendedor');
    });
    test('sin datos: «Vendedor»', () {
      expect(nombreVendedorVentaSuplemento({}), 'Vendedor');
    });
    test('con nombre: el nombre', () {
      expect(
          nombreVendedorVentaSuplemento(
              {'vendedor_id': 1, 'vendedor_nombre': 'Duany'}),
          'Duany');
    });
  });
}
