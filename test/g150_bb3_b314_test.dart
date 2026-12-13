// 1.50 B3-14: el preview lleva fila-resumen fija junto a
// los botones y PagoScreen ofrece «Cambiar» en su preview
// (permiteCambiar) reabriendo el Paso 1 en bucle, sin
// cancelar el cobro. Widget a 384 dp.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/preview_cobro.dart';

void main() {
  testWidgets('la fila-resumen fija se pinta junto a Confirmar',
      (tester) async {
    tester.view.physicalSize = const Size(384, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: PreviewCobroScreen(
        nombreCliente: 'Cliente Prueba',
        montoTexto: '2 500 CUP',
        metodoTexto: 'Efectivo',
        periodoTexto: 'Mensual',
        nuevoVencimientoTexto: '13/01/2027',
        fechaTexto: '13/12/2026',
        permiteCambiar: true,
      ),
    ));
    await tester.pump();
    expect(find.text('2 500 CUP · Efectivo · Mensual'), findsOneWidget);
    expect(find.text('Cambiar período o método'), findsOneWidget);
    expect(find.text('Confirmar cobro'), findsOneWidget);
  });

  test('PagoScreen pasa permiteCambiar y consume cambiar en bucle', () {
    final s = File('lib/ui/pago.dart').readAsStringSync();
    expect(s, contains('permiteCambiar: true,'));
    expect(
        s, contains('if (resultadoCobro != ResultadoCobro.cambiar) break;'));
  });
}
