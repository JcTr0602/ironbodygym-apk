// 1.50 B1b-01: en el Panel del dueño, el bloque «Hoy hay que…»
// va SOBRE la tarjeta héroe del mes (en día tranquilo no pinta).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('B1b-01: urgencias antes que el héroe en el build del dueño', () {
    final s = File('lib/ui/dashboard.dart').readAsStringSync();
    final iUrg = s.indexOf('_bloqueHoyHayQue(),', s.indexOf('Widget build('));
    final iHeroe = s.indexOf('_tarjetaHeroe(),', s.indexOf('Widget build('));
    expect(iUrg, greaterThan(0));
    expect(iHeroe, greaterThan(iUrg));
    expect(s, contains('1.50 (B1b-01)'));
  });
}
