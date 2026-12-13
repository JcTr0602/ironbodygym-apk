/// 1.50 (B4a-06): el destino del vacío de una pestaña de
/// Listas es la primera pestaña con filas en círculo; sin
/// filas en ninguna, no hay destino (-1) y el vacío no
/// ofrece acción.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/listas.dart';

void main() {
  test('primera con filas tras la actual', () {
    expect(pestanaDestinoVacioListas([0, 0, 0, 0, 7], 0), 4);
    expect(pestanaDestinoVacioListas([0, 3, 0, 0, 7], 0), 1);
  });

  test('busca en círculo: tras «Al día» vuelve a «Hoy»', () {
    expect(pestanaDestinoVacioListas([5, 0, 0, 0, 0], 4), 0);
    expect(pestanaDestinoVacioListas([0, 0, 2, 0, 0], 3), 2);
  });

  test('sin filas en ninguna otra: -1', () {
    expect(pestanaDestinoVacioListas([0, 0, 0, 0, 0], 2), -1);
    // Solo la propia tiene filas: no se salta a sí misma.
    expect(pestanaDestinoVacioListas([0, 0, 9, 0, 0], 2), -1);
  });
}
