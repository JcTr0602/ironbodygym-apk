/// 1.50 (B4b-07) — test de criterio: la lista de Pagaron
/// es ListView.separated con divisor a 68 dp y la fecha
/// va en AppTexto.secundario.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pagaron_mes: separated + fecha en secundario', () {
    final s = File('lib/ui/pagaron_mes.dart').readAsStringSync();
    expect(s.contains('ListView.separated('), isTrue);
    expect(s.contains('indent: 68'), isTrue);
    final i = s.indexOf("'Pagado hasta: '");
    expect(s.substring(i, i + 220).contains('AppTexto.secundario'),
        isTrue);
  });
}
