// 1.50 S2-4 (A10-30·k): al guardar una rutina, si el catálogo
// no pudo comprobarse hay aviso y confirmación explícita.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-30·k · puerta de catálogo no comprobado en _guardar', () {
    final src = File('lib/ui/editor_rutinas_gym.dart').readAsStringSync();
    expect(src.contains('No se pudo comprobar la Guía'), isTrue);
    expect(src.contains('if (_cargandoCatalogo || _errorCatalogo)'), isTrue);
    expect(src.contains('sigueSinCatalogo != true'), isTrue);
  });
}
