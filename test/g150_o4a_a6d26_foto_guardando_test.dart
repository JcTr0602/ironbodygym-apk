// 1.50 · A6d-26 — Mientras encolarFoto copia, ni dispose
// ni «Quitar foto» borran el original; «Quitar foto» se
// deshabilita durante _guardando.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/inscribir.dart').readAsStringSync();

  test('la ventana de copia se marca y se libera en finally', () {
    expect(src, contains('bool _fotoEncolandose = false;'));
    expect(src, contains('Future<void> _encolarFotoSegura({'));
    expect(src, contains('_fotoEncolandose = false;'));
  });

  test('dispose difiere el borrado y Quitar foto se bloquea guardando',
      () {
    expect(src, contains('if (foto != null && !_fotoEncolandose) {'));
    expect(src, contains('onPressed: _guardando\n                                ? null'));
  });
}
