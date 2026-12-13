/// 1.50 (B4a-04): el pre-llenado de Inscribir desde el
/// vacío de Buscar clasifica lo tecleado: dígitos = el
/// teléfono; texto = el nombre; vacío = nada.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/buscar.dart';

void main() {
  test('nombre tecleado va a nombre', () {
    final pre = prellenadoInscribirBuscar('  Yuniel García ');
    expect(pre.nombre, 'Yuniel García');
    expect(pre.telefono, isNull);
  });

  test('teléfono tecleado (con espacios o prefijo) va a teléfono', () {
    expect(prellenadoInscribirBuscar('5819 1577').telefono, '58191577');
    expect(prellenadoInscribirBuscar('58191577').nombre, isNull);
  });

  test('consulta vacía o corta no pre-llena nada', () {
    expect(prellenadoInscribirBuscar('   ').nombre, isNull);
    expect(prellenadoInscribirBuscar('   ').telefono, isNull);
    // Un número corto no es un teléfono: queda como nombre
    // (la vía de id exacto ya lo rescató en la búsqueda).
    expect(prellenadoInscribirBuscar('123').telefono, isNull);
  });
}
