/// 1.50 · A5e-11…A5e-17/A5e-19 — contratos de fuente de
/// tarifas_especiales.dart.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String get _src =>
    File('lib/ui/tarifas_especiales.dart').readAsStringSync();

void main() {
  test('A5e-11: el selector multi captura el fallo de listaClientes',
      () {
    expect(_src, contains('bool _errorCargaSel = false;'));
    expect(_src, contains("AppLog.error('tarifas', "
        "'selector_clientes_fallo'"));
    expect(_src, contains('Future<void> _cargarClientes()'));
  });

  test('A5e-11: el selector pinta EstadoError reintentable', () {
    expect(_src, contains('_errorCargaSel'));
    expect(_src, contains('onReintentar: _cargarClientes'));
  });
}
