/// 1.50 (B4b-04): el filtro de Pagaron usa el núcleo común
/// de tokens sin tildes (vía _visibles sobre las filas).
/// Se prueba el predicado que la pantalla aplica.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/listas.dart';

void main() {
  test('tokens sin tildes en cualquier orden', () {
    final c = {'nombre': 'Juan Pérez'};
    expect(coincideBusquedaListas(c, 'perez juan'), isTrue);
    expect(coincideBusquedaListas({'nombre': 'José Díaz'}, 'jose'),
        isTrue);
    expect(coincideBusquedaListas(c, 'juan luis'), isFalse);
  });
}
