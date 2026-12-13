/// 1.50 (B4a-03, MATIZADA): el vacío por búsqueda de Listas
/// acotaba a la pestaña pero no decía si la persona estaba
/// en otra; el conteo cruzado lo dice. Y el panel/lupa usa
/// el núcleo común de coincidencia de Listas.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/listas.dart';
import 'package:ironbody_gym/ui/panel_buscador.dart';

void main() {
  test('conteo cruzado: nombra las demás pestañas con filas', () {
    expect(
        textoConteoCruzadoListas(
            pestanaActual: 0, conteosPorPestana: [0, 0, 0, 0, 3]),
        ' Hay 3 en «Al día».');
    expect(
        textoConteoCruzadoListas(
            pestanaActual: 4, conteosPorPestana: [2, 0, 1, 0, 0]),
        ' Hay 2 en «Hoy», 1 en «Atrasados -30d y sin fecha».');
  });

  test('conteo cruzado: vacío si nadie más tiene filas', () {
    expect(
        textoConteoCruzadoListas(
            pestanaActual: 0, conteosPorPestana: [0, 0, 0, 0, 0]),
        '');
    // La propia pestaña no se cuenta a sí misma.
    expect(
        textoConteoCruzadoListas(
            pestanaActual: 4, conteosPorPestana: [0, 0, 0, 0, 5]),
        '');
  });

  test('panel: el núcleo común encuentra por tokens sin '
      'tildes en cualquier orden y por carnet', () {
    final clientes = [
      {'id': 1, 'nombre': 'Juan Pérez', 'telefono': '55551111'},
      {
        'id': 2,
        'nombre': 'Ana Díaz',
        'telefono': '55552222',
        'carnet': '90010112345'
      },
    ];
    expect(buscarClientesPanel('perez juan', clientes).map((c) => c['id']),
        contains(1));
    // El núcleo común también encuentra por dígitos del
    // carnet (en el panel, una consulta de solo dígitos va
    // por su vía de teléfono, que es su extra conservado).
    expect(coincideBusquedaListas(clientes[1], '900101'), isTrue);
    expect(coincideBusquedaListas(clientes[0], '900101'), isFalse);
  });
}
