// 1.50 · A6c-21 (ADJ-150-11 acotada) — _phPorCliente se
// reemplaza entero en cada lectura exitosa; ante un fallo
// se conserva el respaldo marcado antiguo.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/congelaciones.dart').readAsStringSync();

  test('el mapa ya no es final y se reemplaza en lectura exitosa', () {
    expect(src, contains('Map<int, String> _phPorCliente = {};'));
    expect(src, contains('_phPorCliente = nuevo;'));
    expect(src, isNot(contains('_phPorCliente[id] = ph;')));
  });

  test('el fallo conserva el respaldo y lo marca antiguo', () {
    expect(src, contains('bool _phRespaldoAntiguo = false;'));
    expect(src, contains('_phRespaldoAntiguo = true'));
    expect(src, contains('_phRespaldoAntiguo = false'));
  });
}
