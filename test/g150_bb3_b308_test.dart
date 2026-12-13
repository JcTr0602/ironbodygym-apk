// 1.50 B3-08: la línea bajo el selector de Período ya no
// dice «método elegido abajo» (el método va arriba desde
// F2A-15); los chips de método son ChoiceChip con su
// precio derivado del motor en las opciones de Período.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la referencia al método dice arriba, no abajo', () {
    final s = File('lib/ui/dialogo_pago.dart').readAsStringSync();
    expect(s, isNot(contains('de pago elegido abajo')));
    expect(s, contains('de pago elegido arriba'));
  });
}
