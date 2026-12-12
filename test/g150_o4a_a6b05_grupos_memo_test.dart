// 1.50 · A6b-05 (ADJ-150-10 acotada) — SOLO la memoización de
// agruparFotosPorMes: el build ya no re-parsea en cada frame;
// la virtualización de la galería queda fuera de la pieza.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/fotos_progreso_nube_ficha.dart').readAsStringSync();

  test('el build usa los grupos memoizados, no la función cruda', () {
    expect(src, contains('final grupos = _gruposFotosMemo();'));
    expect(src, isNot(contains('final grupos = agruparFotosPorMes(_fotos);')));
  });

  test('la memo se invalida por identidad de la lista', () {
    expect(src, contains('identical(_fotosMemoRef, _fotos)'));
    expect(src, contains('_gruposMemo = agruparFotosPorMes(_fotos);'));
  });
}
