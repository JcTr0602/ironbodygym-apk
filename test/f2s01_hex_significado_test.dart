/// F2S-01 (1.48): un hex, un significado — guardián de la
/// triple asignación de #D9A441 (caja/efectivo/Casa) y del
/// dorado de Casa compartido con el ámbar de alerta.
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('F2S-01: #D9A441 es solo de casaDorado', () {
    expect(AppColores.casaDorado, const Color(0xFFD9A441));
    expect(AppColores.moduloCaja, isNot(AppColores.casaDorado));
    expect(AppColores.metodoEfectivo, isNot(AppColores.casaDorado));
    expect(AppColores.moduloCaja, isNot(AppColores.metodoEfectivo));
  });

  test('F2S-01: doradoReal no comparte hex con alerta', () {
    expect(AppColores.doradoReal, isNot(AppColores.alerta));
  });

  test('F2S-01: la familia casa* declara su par oscuro (D12)', () {
    expect(AppColores.casaFondoOscuro, isNot(AppColores.casaFondo));
    expect(AppColores.casaIconoOscuro, isNot(AppColores.casaIcono));
    expect(AppColores.casaTextoOscuro, isNot(AppColores.casaTexto));
  });
}
