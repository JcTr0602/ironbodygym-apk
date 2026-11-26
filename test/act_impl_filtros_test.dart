// ACT-IMPL-13: la hoja de filtros lee los importes como
// los escribe una persona en Cuba (coma decimal) y un
// «rango» sin extremos no es un filtro. parseMontoFiltro
// es la lectura única de esos campos.
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_ironbody/ui/actividad.dart';

void main() {
  group('ACT-IMPL-13 · parseMontoFiltro', () {
    test('coma decimal', () {
      expect(parseMontoFiltro('1500,50'), 1500.50);
      expect(parseMontoFiltro('0,5'), 0.5);
    });

    test('punto decimal y enteros, como siempre', () {
      expect(parseMontoFiltro('1500.50'), 1500.50);
      expect(parseMontoFiltro('2000'), 2000.0);
    });

    test('espacios alrededor y dentro se ignoran', () {
      expect(parseMontoFiltro('  2 500,75 '), 2500.75);
    });

    test('vacío o ilegible → null (sin filtro)', () {
      expect(parseMontoFiltro(''), isNull);
      expect(parseMontoFiltro('   '), isNull);
      expect(parseMontoFiltro('abc'), isNull);
      expect(parseMontoFiltro('1,2,3'), isNull);
    });
  });
}
