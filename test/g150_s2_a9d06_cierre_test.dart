// 1.50 A9d-06 (CONSERVAR): pixelRatio 3.0 del cierre.
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
void main() {
  test('cierre_turno comparte a pixelRatio 3.0', () {
    final s = File('lib/ui/cierre_turno.dart').readAsStringSync();
    expect(s, contains('pixelRatio: 3.0'));
    expect(s, contains('A9d-06 (CONSERVAR)'));
  });
}
