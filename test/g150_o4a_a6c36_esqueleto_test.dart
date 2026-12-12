// 1.50 · A6c-36 — El esqueleto de Congelaciones solo tapa
// la primera carga: con lista ya pintada, un refresco no
// desmonta la bandeja.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/congelaciones.dart').readAsStringSync();

  test('la guarda del esqueleto exige lista vacía', () {
    expect(src, contains('body: _cargando && _lista.isEmpty'));
  });
}
