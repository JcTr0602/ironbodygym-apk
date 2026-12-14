/// 1.50 (B10a-13, MATIZADA) — BotonCobroRapidoFila se
/// anuncia como botón con su estado habilitado (el
/// Tooltip ya daba la etiqueta); el tamaño no cambia:
/// 48×48 es el objetivo de la casa desde 1.25.
library;

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';

void main() {
  testWidgets('B10a-13: botón anunciado, habilitado según su estado',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            BotonCobroRapidoFila(onPressed: () {}),
            const BotonCobroRapidoFila(onPressed: null),
          ],
        ),
      ),
    ));
    await tester.pump();
    final botones = tester
        .widgetList<BotonCobroRapidoFila>(find.byType(BotonCobroRapidoFila))
        .toList();
    expect(botones.length, 2);
    final iconos = find.byIcon(Icons.payments_rounded);
    expect(iconos, findsNWidgets(2));
    final activo = tester.getSemantics(iconos.at(0));
    expect(activo.flagsCollection.isButton, isTrue);
    expect(activo.flagsCollection.isEnabled, ui.Tristate.isTrue);
    final apagado = tester.getSemantics(iconos.at(1));
    expect(apagado.flagsCollection.isButton, isTrue);
    expect(apagado.flagsCollection.isEnabled, ui.Tristate.isFalse);
    // El círculo conserva sus 48×48 exactos.
    expect(
        tester.getSize(find.byWidget(botones[0])), const Size(48, 48));
    handle.dispose();
  });
}
