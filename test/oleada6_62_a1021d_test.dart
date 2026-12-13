/// Oleada 6-2 · A10-21·d — lecturas tolerantes de Buscar:
/// id como texto y textos no-String no tumban la fila.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/buscar.dart';

void main() {
  test('A10-21·d · idSeguroBuscar y textoSeguroBuscar', () {
    expect(idSeguroBuscar(7), 7);
    expect(idSeguroBuscar(7.9), 7);
    expect(idSeguroBuscar('42'), 42);
    expect(idSeguroBuscar('x'), isNull);
    expect(idSeguroBuscar(null), isNull);
    expect(textoSeguroBuscar('2027-01-01'), '2027-01-01');
    expect(textoSeguroBuscar(20270101), '20270101');
    expect(textoSeguroBuscar(null), isNull);
  });
}
