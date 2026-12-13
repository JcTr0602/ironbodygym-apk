/// 1.50 (B4b-12) — test de criterio: con filas en pantalla,
/// un fallo de recarga deja franja persistente y el
/// reintento (franja y EstadoError) pasa por _actualizar.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pagaron_mes: franja persistente + reintento por _actualizar', () {
    final s = File('lib/ui/pagaron_mes.dart').readAsStringSync();
    expect(s.contains("ValueKey('pagaron-franja-error')"), isTrue);
    expect(s.contains('_errorCarga && _filas.isNotEmpty'), isTrue);
    expect(s.contains('onReintentar: _actualizar'), isTrue);
    expect(s.contains('onReintentar: _cargar'), isFalse);
  });
}
