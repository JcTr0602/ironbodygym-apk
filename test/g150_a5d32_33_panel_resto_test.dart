/// 1.50 · A5d-32/A5d-33 — contratos de fuente de
/// panel_resto_caja.dart: degradación declarada del roster y
/// conteo Plus filtrado por el rango.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String get _src =>
    File('lib/ui/panel_resto_caja.dart').readAsStringSync();

void main() {
  test('A5d-32: el catch de usuarios_apk loguea y marca degradación',
      () {
    expect(_src, contains('usuarios_apk_ilegible'));
    expect(_src, contains('bool _rosterDegradado = false;'));
    expect(_src, contains('_rosterDegradado = rosterDegradado;'));
  });

  test('A5d-32: aviso visible de degradación en la pantalla', () {
    expect(_src, contains('if (_rosterDegradado)'));
    expect(_src, contains('puede faltar algún'));
    expect(_src, contains('entrenador sin cobros este mes.'));
  });

  test('A5d-33: el conteo Plus se filtra por _desde/_hasta', () {
    expect(
        _src,
        contains(
            'if (f.compareTo(_desde) >= 0 && f.compareTo(_hasta) <= 0)'));
    // El dinero sigue entrando a las filas: resumenIngresos lo
    // filtra por rango como antes (dinero intacto).
    expect(_src,
        contains("filas.add(FilaIngreso('plus', 'transferencia'"));
  });
}
