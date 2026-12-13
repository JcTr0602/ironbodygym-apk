/// 1.50 (B4a-05): la franja persistente de pausas sin
/// verificar se pinta a 384 dp sin desbordar, dice la
/// consecuencia y su «Reintentar» dispara la acción.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/aviso_persistente.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('franja de pausas sin verificar a 384 dp',
      (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    var reintentos = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: FranjaPausasSinVerificar(
            onReintentar: () => reintentos++),
      ),
    ));
    expect(find.byKey(const ValueKey('franja-pausas-sin-verificar')),
        findsOneWidget);
    expect(find.textContaining('sin verificar'), findsOneWidget);
    await tester.tap(find.text('Reintentar'));
    expect(reintentos, 1);
    expect(tester.takeException(), isNull);
  });
}
