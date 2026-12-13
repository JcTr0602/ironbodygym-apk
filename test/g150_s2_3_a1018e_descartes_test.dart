// 1.50 S2-3 (A10-18·e): la tarjeta de descartes de
// dinero solo se vacía tras escritura con éxito; con
// fallo muestra el error y permanece (reintento).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-18·e · vaciado solo tras éxito', () {
    final src = File('lib/ui/cola.dart').readAsStringSync();
    expect(src.contains('descartes_reconocer_fallo'), isTrue);
    final i = src.indexOf('descartes_reconocer_fallo');
    final tramo = src.substring(i, i + 600);
    // Tras el fallo hay return: no se llega al vaciado.
    expect(tramo.contains('return;'), isTrue);
  });
}
