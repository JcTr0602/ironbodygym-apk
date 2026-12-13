// 1.50 S2-4 (A10-27·l): las tres secciones del panel de
// Comunidad cargan en paralelo, con error independiente.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-27·l · _cargarTodo paralelo e independiente', () {
    final src = File('lib/ui/panel_comunidad.dart').readAsStringSync();
    expect(src.contains('Future<void> _cargarTodo()'), isTrue);
    expect(
        src.contains(
            'await Future.wait([_cargar(), _cargarReportes(), _cargarHistorial()]);'),
        isTrue);
    expect(src.contains('unawaited(_cargarTodo());'), isTrue);
    // Cada sección conserva su propio fallo.
    expect(src.contains('_falloCarga'), isTrue);
    expect(src.contains('_falloReportes'), isTrue);
    expect(src.contains('_falloHistorial'), isTrue);
  });
}
