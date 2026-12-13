/// 1.50 (B4a-01): antes de la primera búsqueda la franja del
/// Directorio y la hoja de filtros afirmaban «0 clientes» /
/// «Todos (0)» sobre un espejo aún sin cargar. Sin buscar no
/// hay conteo: se dice «cargando» / «…», nunca un cero falso.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/buscar.dart';

void main() {
  test('franja sin buscar: no afirma cero', () {
    expect(
        textoFranjaBuscar(
            busco: false, total: 0, filtrados: 0, hayFiltro: false),
        'Cargando clientes…');
    expect(
        textoFranjaBuscar(
            busco: false, total: 0, filtrados: 0, hayFiltro: true),
        isNot(contains('0 clientes')));
  });

  test('franja tras buscar: total y filtrado sobre total', () {
    expect(
        textoFranjaBuscar(
            busco: true, total: 42, filtrados: 42, hayFiltro: false),
        '42 clientes');
    expect(
        textoFranjaBuscar(
            busco: true, total: 42, filtrados: 3, hayFiltro: true),
        '3 de 42 clientes');
    // Tras buscar, un cero real SÍ se afirma (espejo vacío verificado).
    expect(
        textoFranjaBuscar(
            busco: true, total: 0, filtrados: 0, hayFiltro: false),
        '0 clientes');
  });

  test('conteo de la hoja: «…» antes de buscar, número después', () {
    expect(conteoHojaBuscar(false, 0), '…');
    expect(conteoHojaBuscar(true, 0), '0');
    expect(conteoHojaBuscar(true, 7), '7');
  });
}
