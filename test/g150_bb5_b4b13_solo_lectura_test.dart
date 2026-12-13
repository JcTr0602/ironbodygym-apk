/// 1.50 (B4b-13) — test de criterio: la fila del entrenador
/// señala su solo-lectura con ojo + tooltip, sin navegación.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pagaron_mes: señal de solo lectura para el entrenador', () {
    final s = File('lib/ui/pagaron_mes.dart').readAsStringSync();
    expect(s.contains('Icons.visibility_outlined'), isTrue);
    expect(s.contains("message: 'Solo lectura'"), isTrue);
    // El comportamiento no cambia: sin dueño no hay onTap.
    expect(s.contains('onTap: !esDueno'), isTrue);
  });
}
