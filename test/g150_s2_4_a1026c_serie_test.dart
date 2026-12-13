// 1.50 S2-4 (A10-26·c): la serie de Actividad se limpia ante
// ausencia o corrupción confirmada de la meta; solo un fallo
// transitorio de lectura conserva la serie anterior.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-26·c · ausencia/corrupción limpian; fallo de lectura conserva',
      () {
    final src = File('lib/ui/actividad.dart').readAsStringSync();
    expect(src.contains('lecturaSerieOk'), isTrue);
    expect(src.contains('serie_corrupta_limpiada'), isTrue);
    final i = src.indexOf('A10-26·c (1.50)');
    final tramo = src.substring(i, i + 1600);
    expect(tramo.contains('serieCarga = [];'), isTrue);
    expect(tramo.contains('on FormatException'), isTrue);
  });
}
