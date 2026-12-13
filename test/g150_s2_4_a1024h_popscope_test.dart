// 1.50 S2-4 (A10-24·h): el diálogo de resultados masivos solo
// se cierra por la acción explícita de entrega de PINs.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-24·h · PopScope(canPop: false) en resultados masivos', () {
    final src = File('lib/ui/control_acceso.dart').readAsStringSync();
    final dialogo = src.substring(src.indexOf('class DialogoResultadosMasivos'));
    expect(dialogo.contains('PopScope('), isTrue);
    expect(dialogo.contains('canPop: false'), isTrue);
    expect(dialogo.contains('Ya los envié (Cerrar)'), isTrue);
  });
}
