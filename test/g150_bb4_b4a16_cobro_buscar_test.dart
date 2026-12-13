/// 1.50 (B4a-16): tras cobrar desde Buscar solo se
/// re-busca si el cobro se guardó y hay filtros activos;
/// sin filtros la fila se parchea en memoria con el sello
/// «Cobrado», y si se deshizo no se re-busca.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/buscar.dart';

void main() {
  test('matriz de re-búsqueda tras el cobro', () {
    expect(
        debeRebuscarTrasCobroBuscar(guardado: true, sinFiltros: true),
        isFalse);
    expect(
        debeRebuscarTrasCobroBuscar(guardado: true, sinFiltros: false),
        isTrue);
    expect(
        debeRebuscarTrasCobroBuscar(guardado: false, sinFiltros: true),
        isFalse);
    expect(
        debeRebuscarTrasCobroBuscar(guardado: false, sinFiltros: false),
        isFalse);
  });
}
