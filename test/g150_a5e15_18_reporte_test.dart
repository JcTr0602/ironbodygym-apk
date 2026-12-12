/// 1.50 · A5e-15/A5e-18 — contratos de fuente de
/// reporte_mensual_diarios.dart.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String get _src =>
    File('lib/ui/reporte_mensual_diarios.dart').readAsStringSync();

void main() {
  test('A5e-15: token de generación en la carga del reporte', () {
    expect(_src, contains('int _genCarga = 0;'));
    expect(_src, contains('final gen = ++_genCarga;'));
    expect(_src, contains('await _cargarDatos(gen);'));
    expect(_src, contains('if (mounted && gen == _genCarga)'));
  });

  test('A5e-15: el mes se congela antes del await', () {
    final i = _src.indexOf('final mes = _mes;');
    final j = _src.indexOf('resumenMensualDiarios(mes.year');
    expect(i, greaterThanOrEqualTo(0));
    expect(j, greaterThan(i));
  });

  test('A5e-18: _errorCarga guarda el diagnóstico, no un bool', () {
    expect(_src, contains('String? _errorCarga;'));
    expect(_src, isNot(contains('bool _errorCarga')));
    expect(_src, contains('mensajeErrorAmable(e)'));
    expect(_src, contains('detalle: _errorCarga,'));
    expect(_src,
        isNot(contains('Revisa la conexión o vuelve a intentarlo.')));
  });
}
