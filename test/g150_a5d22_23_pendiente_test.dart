/// 1.50 · A5d-22/A5d-23 — contratos de fuente de pendiente.dart:
/// token de generación en la carga y condición del banner de
/// foto vieja que mira todas las listas del entrenador.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String get _src => File('lib/ui/pendiente.dart').readAsStringSync();

void main() {
  test('A5d-22: _cargar toma token y _cargarDatos lo recibe', () {
    expect(_src, contains('int _genCarga = 0;'));
    expect(_src, contains('final gen = ++_genCarga;'));
    expect(_src, contains('await _cargarDatos(gen);'));
    expect(_src, contains('Future<void> _cargarDatos(int gen)'));
  });

  test('A5d-22: las fotos solo se aplican con la generación vigente',
      () {
    // Dueño y entrenador: ambas aplicaciones de setState guardadas.
    expect('gen == _genCarga'.allMatches(_src).length,
        greaterThanOrEqualTo(3));
    expect(_src, contains('if (mounted && gen == _genCarga)'));
  });

  test('A5d-22: el finally solo baja _cargando en la carga vigente',
      () {
    expect(
        _src,
        contains(
            'if (mounted && gen == _genCarga && _cargando)'));
  });

  test('A5d-23: el banner de foto vieja mira diarios/servicios/USD',
      () {
    expect(_src, contains('_diarios.isNotEmpty ||'));
    expect(_src, contains('_servicios.isNotEmpty ||'));
    expect(_src, contains('_suplementos.isNotEmpty ||'));
    expect(_src, contains('_totalUsd > 0))'));
  });

  test('A5d-23: EstadoError solo sin ningún dato en pantalla', () {
    expect(_src, contains('_diarios.isEmpty &&'));
    expect(_src, contains('_servicios.isEmpty &&'));
    expect(_src, contains('_suplementos.isEmpty &&'));
    expect(_src, contains('_totalUsd <= 0'));
  });
}
