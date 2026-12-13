// 1.50 B1b-09: «Mis cobros» en una sola tarjeta segmentada.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fuera _tarjetaSimple; la banda usa _segmentoSimple x3', () {
    final s = File('lib/ui/dashboard.dart').readAsStringSync();
    expect(s, isNot(contains('_tarjetaSimple(')));
    expect(s, contains('Widget _segmentoSimple('));
    final usos = RegExp(r"_segmentoSimple\(").allMatches(s).length;
    // 1 definición + 3 usos en la banda.
    expect(usos, 4);
  });
}
