// 1.50 B2b-05: «Estado» con rótulo, buscador solo con
// >6 entradas y el acumulado junto al título.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha_secciones.dart').readAsStringSync();

  test('Estado es botón con rótulo, no IconButton huérfano', () {
    expect(s, contains("label: const Text('Estado')"));
    expect(s, isNot(contains("tooltip: 'Estado de cuenta',")));
  });

  test('buscador condicionado y acumulado una sola vez junto al título', () {
    expect(s, contains('if (todas.length > 6 || buscando)'));
    expect("'Acumulado: ".allMatches(s).length, 1);
    final iTitulo = s.indexOf("Text('Historial'");
    final iAcum = s.indexOf("'Acumulado: ");
    final iBuscador = s.indexOf('labelText:');
    expect(iAcum, greaterThan(iTitulo));
    expect(iAcum, lessThan(iBuscador));
  });
}
