// 1.50 · A6c-25 — _filaHistorial ya no castea m['medidas']
// a ciegas: la guarda is Map evita el crash en build con
// medidas ausentes o corruptas.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/medidas_cliente.dart').readAsStringSync();
  final ini = src.indexOf('Widget _filaHistorial');
  final f = src.substring(ini, ini + 1500);

  test('_filaHistorial guarda el mapa de medidas con is Map', () {
    expect(f, contains("m['medidas'] is Map"));
    expect(f, isNot(contains("(m['medidas'] as Map<String, dynamic>)")));
  });
}
