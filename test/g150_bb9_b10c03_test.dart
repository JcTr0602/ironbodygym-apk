// 1.50 (B10c-03, CONFIRMADA) — la celda del buzón
// garantiza 48 dp (a una línea medía ≈44,8), como sus
// hermanas de banda.
// Test de fuente (patrón BB-1, métodos privados de
// Home).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/home.dart').readAsStringSync();
  final ini = s.indexOf('Widget _celdaBuzon(');
  final celda = s.substring(ini, s.indexOf('void _abrirBuzon', ini));

  test('B10c-03: la celda declara minHeight 48', () {
    expect(celda, contains('BoxConstraints(minHeight: 48)'));
    expect(celda, contains('B10c-03'));
  });
}
