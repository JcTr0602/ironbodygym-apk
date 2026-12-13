/// 1.50 (B5b-18, CONFIRMADA) — el botón de cobro por
/// fila lleva un Material transparente propio sobre su
/// degradado: la onda del toque se pinta sobre la
/// decoración, no debajo, y el toque sigue cobrando.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('Material propio sobre el degradado y toque vivo',
      (tester) async {
    var toques = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: Center(
          child: BotonCobroRapidoFila(onPressed: () => toques++),
        ),
      ),
    ));
    final materiales = find.descendant(
        of: find.byType(BotonCobroRapidoFila),
        matching: find.byType(Material));
    expect(materiales, findsWidgets);
    final material = tester
        .widgetList<Material>(materiales)
        .firstWhere((m) => m.type == MaterialType.transparency,
            orElse: () => throw StateError('sin Material propio'));
    expect(material.type, MaterialType.transparency);
    await tester.tap(find.byType(BotonCobroRapidoFila));
    await tester.pump();
    expect(toques, 1);
  });
}
