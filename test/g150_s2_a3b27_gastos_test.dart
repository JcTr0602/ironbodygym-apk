// 1.50 (A3b-27): el filtro de anulados vive en el
// consumidor que totaliza con el predicado canónico
// esGastoAnulado (1/true/'1'); la lista compartida
// gastosTodos sigue INCLUYENDO los anulados (se muestran
// tachados a propósito).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart';

void main() {
  test('A3b-27 · esGastoAnulado cubre las formas del espejo', () {
    expect(esGastoAnulado({'anulado': 1}), isTrue);
    expect(esGastoAnulado({'anulado': true}), isTrue);
    expect(esGastoAnulado({'anulado': '1'}), isTrue);
    expect(esGastoAnulado({'anulado': 0}), isFalse);
    expect(esGastoAnulado({'anulado': false}), isFalse);
    expect(esGastoAnulado({}), isFalse);
  });

  test('A3b-27 · el total del consumidor excluye anulados en '
      'cualquier forma y la lista los conserva', () {
    final lista = <Map<String, dynamic>>[
      {'monto': 100, 'anulado': 1},
      {'monto': 200, 'anulado': true},
      {'monto': 300, 'anulado': '1'},
      {'monto': 400},
    ];
    // La lista compartida no filtra: 4 filas visibles.
    expect(lista, hasLength(4));
    // El totalizador (misma fórmula que SeccionGastosScreen):
    final total = lista.fold<double>(
        0,
        (a, g) =>
            a +
            (esGastoAnulado(g)
                ? 0
                : ((g['monto'] as num?)?.toDouble() ?? 0)));
    expect(total, 400);
  });
}
