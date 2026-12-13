// 1.50 S2-4 (A10-27·k): la salida se confirma solo con texto
// de IA generado sin aplicar o cierre IA pendiente; la IA en
// vuelo no gana diálogo.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/editor_plan_nutricional.dart';

void main() {
  test('A10-27·k · decisión de salida por IA', () {
    expect(
        debeConfirmarSalidaPorIa(
            textoIaGeneradoSinAplicar: true, cierreIaPendiente: false),
        isTrue);
    expect(
        debeConfirmarSalidaPorIa(
            textoIaGeneradoSinAplicar: false, cierreIaPendiente: true),
        isTrue);
    expect(
        debeConfirmarSalidaPorIa(
            textoIaGeneradoSinAplicar: false, cierreIaPendiente: false),
        isFalse);
    final src = File('lib/ui/editor_plan_nutricional.dart').readAsStringSync();
    expect(src.contains('canPop: !_hayCambios && !_cierreIaPendiente'),
        isTrue);
  });
}
