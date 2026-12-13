// 1.50 A9e-05 (CONSERVAR): sin slivers; paginación de 50.
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
void main() {
  test('mi_nomina pagina de 50 en 50 y no usa slivers', () {
    final s = File('lib/ui/mi_nomina.dart').readAsStringSync();
    expect(s, contains('_ventasVisibles = 50'));
    expect(s, contains('A9e-05 (CONSERVAR)'));
    expect(s, isNot(contains('SliverList')));
  });
}
