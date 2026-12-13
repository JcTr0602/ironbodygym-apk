// 1.50 A8c-27: PopScope en Precios solo con cambios sin guardar.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('PopScope condicionado al criterio de cambios sin guardar', () {
    final s = File('lib/ui/servicios_precios.dart').readAsStringSync();
    expect(s, contains('PopScope'));
    expect(s, contains('canPop: !_hayCambiosSinGuardar'));
    expect(s, contains('_confirmarSalida'));
    expect(s, contains('Seguir editando'));
    // El criterio es el mismo que el de _actualizar.
    expect(s, contains('bool get _hayCambiosSinGuardar'));
    expect(s, contains('final haySucios = _hayCambiosSinGuardar;'));
  });
}
