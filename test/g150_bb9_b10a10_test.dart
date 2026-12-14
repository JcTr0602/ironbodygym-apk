/// 1.50 (B10a-10, MATIZADA, con la fusión B9a-10) —
/// el diálogo «Ir a un mes»: los chevrons de año
/// declaran su suelo de 48 y los chips de mes el suyo
/// (padded, ya desde B6b-10). La mitad de
/// COMPORTAMIENTO de la fusión (B9a-10: el toque en un
/// mes cierra al instante) NO se toca: es la vía
/// principal deliberada de F2S-17 y cambiarla va en el
/// paquete de decisiones a Jc — este test la deja
/// asentada tal cual vive.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';

void main() {
  testWidgets(
      'B10a-10: chevrons de año a 48, chips padded y toque-que-cierra intacto',
      (tester) async {
    String? elegido;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SelectorMes(
          pref: '2026-09',
          prefMaximo: '2026-12',
          onCambio: (v) => elegido = v,
        ),
      ),
    ));
    await tester.pump();
    await tester.tap(find.text('Septiembre de 2026'));
    await tester.pumpAndSettle();
    expect(find.text('Ir a un mes'), findsOneWidget);
    for (final icono in [Icons.chevron_left_rounded, Icons.chevron_right_rounded]) {
      // En el diálogo solo están los de año (los del
      // SelectorMes quedan detrás, pero el finder los
      // contaría también: se acota al diálogo).
      final enDialogo = find.descendant(
        of: find.byType(Dialog),
        matching: find.widgetWithIcon(IconButton, icono),
      );
      expect(enDialogo, findsOneWidget);
      final boton = tester.widget<IconButton>(enDialogo);
      expect(boton.constraints!.minWidth, 48);
      expect(boton.constraints!.minHeight, 48);
    }
    final chip = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'Marzo'));
    expect(chip.materialTapTargetSize, MaterialTapTargetSize.padded);
    // F2S-17 intacto: un toque en un mes cierra
    // devolviendo su AAAA-MM (la propuesta de cambiarlo
    // va a Jc, no se construye).
    await tester.tap(find.widgetWithText(ChoiceChip, 'Marzo'));
    await tester.pumpAndSettle();
    expect(find.text('Ir a un mes'), findsNothing);
    expect(elegido, '2026-03');
  });
}
