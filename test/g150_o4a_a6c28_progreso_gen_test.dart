// 1.50 · A6c-28 — _cargar de Progreso lleva token de
// generación: la respuesta de una carga superada (RPC lenta
// tras pull-to-refresh o guardado) se descarta entera.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/pestana_progreso.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _cargar()');
  final f = src.substring(ini, src.indexOf('Widget build', ini));

  test('la carga captura generación y pinta solo si sigue vigente', () {
    expect(src, contains('int _cargaGen = 0;'));
    expect(f, contains('final gen = ++_cargaGen;'));
    expect(f, contains('bool vigente() => mounted && gen == _cargaGen;'));
    expect(f, contains('if (vigente()) {'));
    expect(f, isNot(contains('if (mounted) {\n        setState(() {\n          // (136-565)')));
  });
}
