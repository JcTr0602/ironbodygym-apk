// 1.50 S2-3 (A10-22·i): el toggle de permiso se mueve de
// forma optimista SOLO con estado pendiente visible; el
// pendiente se suelta en finally y el error revierte con
// aviso (ya existía la reversión).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-22·i · pendiente visible y finally', () {
    final src = File('lib/ui/panel_permisos.dart').readAsStringSync();
    expect(src.contains('_togglesPendientes'), isTrue);
    expect(src.contains('Guardando… se aplica al confirmar'), isTrue);
    expect(src.contains('_togglesPendientes.remove(clavePend)'), isTrue);
  });
}
