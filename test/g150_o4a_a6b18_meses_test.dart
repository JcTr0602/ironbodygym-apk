// 1.50 · A6b-18 — el mes reciente se abre UNA vez por
// cliente/filtro: cerrar el último mes abierto ya no rebota
// (vacío ≠ sin inicializar).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha_secciones.dart').readAsStringSync();

  test('la inicialización es de una sola vez y se resetea al cambiar', () {
    expect(src, contains('bool _mesesInicializados = false;'));
    expect(src, contains('if (!_mesesInicializados && grupos.isNotEmpty) {'));
    expect(src, contains('_mesesInicializados = true;'));
    expect(src, contains('_mesesInicializados = false;'));
    expect(src,
        isNot(contains('if (_mesesAbiertos.isEmpty && grupos.isNotEmpty) {')));
  });
}
