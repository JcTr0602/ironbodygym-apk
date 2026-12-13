/// 1.50 (B4a-12, MATIZADA): la desambiguación de Listas
/// solo se enciende con un homónimo real en la lista
/// visible. (El detalle fino de la rama protegida de
/// FilaCliente quedó con reserva en la propia pieza y se
/// cierra en banco; en el código vivo esa rama ya pinta
/// solo avatar, nombre y candado.)
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/listas.dart';

void main() {
  final filas = [
    {'nombre': 'Juan Pérez'},
    {'nombre': 'Ana Díaz'},
    {'nombre': '  juan pérez '},
  ];

  test('homónimo real (sin mayúsculas ni espacios)', () {
    expect(hayHomonimoEnLista(filas, filas[0]), isTrue);
    expect(hayHomonimoEnLista(filas, filas[2]), isTrue);
  });

  test('sin homónimo: no desambigua', () {
    expect(hayHomonimoEnLista(filas, filas[1]), isFalse);
    expect(hayHomonimoEnLista(filas, {'nombre': ''}), isFalse);
    expect(hayHomonimoEnLista(const [], {'nombre': 'Solo'}), isFalse);
  });
}
