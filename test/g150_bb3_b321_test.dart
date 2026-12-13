// 1.50 B3-21: la hoja de cobro parcial enseña el importe
// formateado (no el texto crudo del pad) y su pie da el
// peso a Confirmar, con el importe en el rótulo; Cancelar
// deja de ser un Expanded equivalente. Widget a 384 dp.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/hoja_cobrar_parcial.dart';

void main() {
  testWidgets('al fijar un atajo, el importe se ve formateado y '
      'Confirmar lo lleva en su rótulo', (tester) async {
    tester.view.physicalSize = const Size(384, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: HojaCobrarParcial(
          nombre: 'Entrenador Prueba',
          total: 5000,
          arrastre: 0,
        ),
      ),
    ));
    await tester.pump();
    // Atajo «Mitad»: 2.500.
    await tester.tap(find.text('Mitad'));
    await tester.pump();
    expect(find.text('2.500'), findsWidgets);
    expect(find.text('Confirmar · 2.500 CUP'), findsOneWidget);
    // Cancelar no es un Expanded del pie.
    final cancelar = find.widgetWithText(OutlinedButton, 'Cancelar');
    expect(cancelar, findsOneWidget);
    expect(
        find.ancestor(
            of: cancelar, matching: find.byType(Expanded)),
        findsNothing);
  });
}
