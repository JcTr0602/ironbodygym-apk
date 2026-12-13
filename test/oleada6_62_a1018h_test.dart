/// Oleada 6-2 · A10-18·h — idsCandadoEnVuelo separa altas
/// y bajas de las ops vivas de candado; payload ilegible u
/// op de otro tipo no aportan evidencia.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/panel_candado.dart';

Map<String, dynamic> _op(Object? payload, {String tipo = 'acceso_bloqueo_set'}) =>
    {'tipo': tipo, 'payload': payload};

void main() {
  test('A10-18·h · altas y bajas se separan por activo', () {
    final ops = [
      _op(jsonEncode({'id': 'c1', 'activo': 1})),
      _op(jsonEncode({'id': 'c2', 'activo': 0})),
      _op(jsonEncode({'id': 'c3'})),
      _op(jsonEncode({'id': 'c4', 'activo': 1}), tipo: 'otro_tipo'),
      _op('no-es-json'),
      _op(jsonEncode({'activo': 1})),
    ];
    expect(idsCandadoEnVuelo(ops, alta: true), {'c1', 'c3'});
    expect(idsCandadoEnVuelo(ops, alta: false), {'c2'});
  });
}
