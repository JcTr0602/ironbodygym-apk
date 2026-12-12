// 1.50 · A6b-34 — «Corregir pago» solo se ofrece con fila de
// pago válida (pagoFila != null, como «Conciliar») y el
// onSelected usa esa fila en vez de castear e['pago'].
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha_secciones.dart').readAsStringSync();

  test('menuCorregir exige pagoFila y onSelected no castea', () {
    expect(src,
        contains("e['tipo'] == 'pago' && pagoFila != null && esAdmin"));
    expect(src, contains('onCorregirPago(pagoFila!);'));
    expect(src, isNot(contains("onCorregirPago(e['pago']")));
  });
}
