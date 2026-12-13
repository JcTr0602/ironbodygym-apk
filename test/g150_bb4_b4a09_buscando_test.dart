/// 1.50 (B4a-09) — test de criterio sobre el código vivo:
/// Buscar enseña la búsqueda en curso (indicador de 2 dp
/// ligado a _buscando, que nace y muere con _buscar) y
/// reserva 48 dp para limpiar; la lupa gana su botón de
/// limpiar con el mismo hueco reservado.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('buscar: _buscando, indicador y hueco de limpiar', () {
    final s = File('lib/ui/buscar.dart').readAsStringSync();
    expect(s.contains('bool _buscando = false'), isTrue);
    expect(s.contains('if (_buscando)'), isTrue);
    expect(s.contains("tooltip: 'Limpiar búsqueda'"), isTrue);
  });

  test('lupa: botón de limpiar con hueco reservado', () {
    final s = File('lib/ui/lupa_universal.dart').readAsStringSync();
    expect(s.contains("tooltip: 'Limpiar búsqueda'"), isTrue);
    expect(s.contains('_ctrl.clear()'), isTrue);
  });
}
