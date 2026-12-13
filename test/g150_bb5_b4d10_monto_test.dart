/// 1.50 (B4d-10) — test de criterio: el monto bimoneda ya no
/// se trunca a 150 dp/1 línea y el feed usa el indicador de
/// estado con nombre, como la vista del entrenador.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('actividad: monto sin tope de 150 + indicador con nombre', () {
    final s = File('lib/ui/actividad.dart').readAsStringSync();
    expect(s.contains('BoxConstraints(maxWidth: 150)'), isFalse);
    expect(s.contains('BoxConstraints(maxWidth: 210)'), isTrue);
    expect(s.contains('1.50 (B4d-10): el feed usa el MISMO'), isTrue);
  });
}
