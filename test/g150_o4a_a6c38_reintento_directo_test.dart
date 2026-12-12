// 1.50 · A6c-38 — El «Reintentar» del diálogo de error de
// WhatsApp invoca _felicitarFlujo directamente: por
// _felicitar rebotaba en la guarda _felicitando.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/cumpleanos.dart').readAsStringSync();

  test('el diálogo de error reintenta por el flujo directo', () {
    expect(src,
        contains('_dialogoErrorWhatsApp(nombre, () => _felicitarFlujo(c));'));
    expect(src,
        isNot(contains('_dialogoErrorWhatsApp(nombre, () => _felicitar(c));')));
  });
}
