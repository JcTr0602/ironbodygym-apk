// 1.50 B2a-15: ritmo vertical uniforme en itemFicha para
// las pestañas; el separador de cabecera se conserva.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha.dart').readAsStringSync();

  test('itemFicha pone el padding uniforme y anula los SizedBox de pestaña',
      () {
    expect(s, contains('{bool uniforme = false})'));
    expect(s, contains('const EdgeInsets.only(bottom: AppEspacio.md),'));
    expect(s, contains('? const SizedBox.shrink()'));
    expect(s, contains('uniforme: true),'));
  });

  test('la cabecera NO usa el modo uniforme (su separador es semántico)', () {
    final i = s.indexOf('itemsCabecera[i], i)');
    expect(i, greaterThan(0));
    expect(s.substring(i - 200, i), isNot(contains('uniforme')));
    expect(s, contains('const _FinCabeceraFicha(),'));
  });
}
