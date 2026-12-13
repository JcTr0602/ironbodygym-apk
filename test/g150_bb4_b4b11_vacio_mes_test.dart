/// 1.50 (B4b-11) — test de criterio: el vacío de Pagaron
/// ya no deja el mes pasado con subtítulo null y el mes
/// actual anuncia el gesto de actualizar y el ⟳.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pagaron_mes: subtítulos del vacío por mes', () {
    final s = File('lib/ui/pagaron_mes.dart').readAsStringSync();
    expect(s.contains('Ese mes no registró pagos'), isTrue);
    expect(s.contains('Puedes bajar la lista para actualizar'),
        isTrue);
    expect(s.contains("? 'Los clientes que paguen aparecerán aquí'\n                                  : null"),
        isFalse);
  });
}
