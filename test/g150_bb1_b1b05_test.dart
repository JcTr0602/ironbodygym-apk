// 1.50 B1b-05: el gráfico va tras el desglose en el Panel del dueño.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('B1b-05: _graficoDias() se pinta después de _desgloses()', () {
    final s = File('lib/ui/dashboard.dart').readAsStringSync();
    final build = s.substring(s.indexOf('Widget build('));
    expect(build.indexOf('_graficoDias(),'),
        greaterThan(build.indexOf('_desgloses(),')));
    expect(build.indexOf('_graficoDias(),'),
        greaterThan(build.indexOf("_bandaIngresos(),")));
  });
}
