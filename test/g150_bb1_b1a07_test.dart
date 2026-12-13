// 1.50 B1a-07: la tira segmentada ya no pinta celda fantasma.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sin índice -1 ni SizedBox fantasma en la retícula 3+2', () {
    final s = File('lib/ui/home.dart').readAsStringSync();
    final ini = s.indexOf('Widget _tiraSegmentadaAlertas(');
    final tira = s.substring(ini, s.indexOf('Widget _segmentoAlerta(', ini));
    expect(tira, isNot(contains('[3, 4, -1]')));
    expect(tira, isNot(contains('idx[k] < 0')));
    expect(tira, contains('filaDe(const [3, 4])'));
    expect(tira, contains('1.50 (B1a-07)'));
  });
}
