// 1.50 S2-4 (A10-26·k): el reintento del borrador IA preserva
// los macros editados a mano y avisa si descarta la propuesta.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-26·k · macros a mano preservados en _activarBorradorSiListo', () {
    final src = File('lib/ui/editor_plan_nutricional.dart').readAsStringSync();
    expect(src.contains('macrosEditadosAMano'), isTrue);
    expect(src.contains('if (listo.traeMacros && !macrosEditadosAMano)'),
        isTrue);
    expect(src.contains('propuestaIaDescartada'), isTrue);
    expect(src.contains('Tus macros editados a mano se conservaron'), isTrue);
  });
}
