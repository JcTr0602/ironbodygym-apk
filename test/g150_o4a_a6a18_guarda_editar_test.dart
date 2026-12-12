// 1.50 · A6a-18 — _editar, _editarSensible, _editarNotas y
// _conciliarDesdeHistorial pasan por la guardia única de la
// ficha (_conGuardaFicha, P-GES-34): sin diálogos/ops duplicados
// por doble toque.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();

  test('las cuatro entradas públicas van bajo la guardia única', () {
    expect(src,
        contains('Future<void> _editar() => _conGuardaFicha(_editarFlujo);'));
    expect(src, contains('_conGuardaFicha(_editarSensibleFlujo)'));
    expect(src,
        contains('Future<void> _editarNotas() => _conGuardaFicha(_editarNotasFlujo);'));
    expect(src,
        contains('_conGuardaFicha(() => _conciliarDesdeHistorialFlujo(pago))'));
  });

  test('los cuerpos viven como flujos separados', () {
    expect(src, contains('Future<void> _editarFlujo() async'));
    expect(src, contains('Future<void> _editarSensibleFlujo() async'));
    expect(src, contains('Future<void> _editarNotasFlujo() async'));
    expect(src, contains('Future<void> _conciliarDesdeHistorialFlujo('));
  });
}
