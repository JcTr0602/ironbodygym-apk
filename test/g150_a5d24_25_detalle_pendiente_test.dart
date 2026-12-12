/// 1.50 · A5d-24/A5d-25 — contratos de fuente de
/// detalle_pendiente.dart: parseo tolerante en el build de la
/// lista y moneda real en el trailing de pago/servicio/diario.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String get _src =>
    File('lib/ui/detalle_pendiente.dart').readAsStringSync();

void main() {
  test('A5d-24: no quedan casts duros as String/as num en el build',
      () {
    expect(_src, isNot(contains('as String)')));
    expect(_src, isNot(contains('as num)')));
    expect(_src, isNot(contains('as int?')));
  });

  test('A5d-24: existen los helpers tolerantes _txt/_num', () {
    expect(_src, contains("String _txt(dynamic v)"));
    expect(_src, contains('double _num(dynamic v)'));
    expect(_txtUsos(), greaterThanOrEqualTo(3));
    expect(_numUsos(), greaterThanOrEqualTo(4));
  });

  test('A5d-25: trailing de servicio/diario/pago usa la moneda del '
      'ítem con fallback CUP', () {
    expect("it['moneda'] ?? 'CUP'".allMatches(_src).length,
        greaterThanOrEqualTo(3));
    expect(_src, isNot(contains("_num(it['total']))} CUP'")));
    expect(_src, isNot(contains("_num(it['monto']))} CUP'")));
  });
}

int _txtUsos() => "_txt(it[".allMatches(_src).length;
int _numUsos() => "_num(it[".allMatches(_src).length;
