// 1.50 A9a-03 (CONSERVAR): run inmediato en la rama de correctiva.
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
void main() {
  test('turno_service mantiene el run(forzar:true) inmediato con su marca', () {
    final s = File('lib/turno_service.dart').readAsStringSync();
    final i = s.indexOf('A9a-03 (CONSERVAR)');
    expect(i, greaterThan(0));
    expect(s.substring(i, i + 500), contains('run(forzar: true)'));
  });
}
