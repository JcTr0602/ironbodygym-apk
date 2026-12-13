// 1.50 A6d-03 (CONSERVAR): relectura final de _precios().
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
void main() {
  test('inscribir re-lee _precios() justo antes de confirmar', () {
    final s = File('lib/ui/inscribir.dart').readAsStringSync();
    final i = s.indexOf('A6d-03 (CONSERVAR)');
    expect(i, greaterThan(0));
    final tramo = s.substring(i, i + 1600);
    expect(tramo, contains('await _precios()'));
    expect(tramo, contains('DialogoConfirmarInscripcion.mostrar'));
  });
}
