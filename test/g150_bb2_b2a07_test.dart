// 1.50 B2a-07 (+B2b-04 fusionada): el fiado abre el
// historial como línea de estado con total; no cierra
// la cronología tras los meses.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha_secciones.dart').readAsStringSync();

  test('la línea de fiados precede a los chips de filtro y a los meses', () {
    final iFiado = s.indexOf("Text('Fiados por pagar'");
    final iChips = s.indexOf("chipFiltro('todo', 'Todo')");
    final iMeses = s.indexOf('for (var g = 0;');
    expect(iFiado, greaterThan(0));
    expect(iFiado, lessThan(iChips));
    expect(iFiado, lessThan(iMeses));
    // Una sola cabecera de fiados en la tarjeta.
    expect("Text('Fiados por pagar'".allMatches(s).length, 1);
  });

  test('la línea de tiempo termina en el último mes', () {
    expect(s, contains('esUltima: g == grupos.length - 1 &&'));
    expect(s, isNot(contains('esUltima: visibles.isEmpty &&')));
  });
}
