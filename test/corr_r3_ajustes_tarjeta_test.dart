/// Corrección ronda 3 (Neon · gestion-tipo-sis) —
/// Ajustes: la fila «Tamaño de letra» conservaba su
/// PROPIA Tarjeta dentro de la Tarjeta del grupo
/// «Apariencia» (ADJ-SISG-10): doble borde, doble sombra
/// y doble margen lateral estrechando el deslizador.
///
/// La fila va ahora directa en el grupo, como las demás.
/// Este test llega a la fila por la vía diseñada (el
/// buscador de ajustes, porque la lista es perezosa) y
/// cuenta las Tarjetas ancestro del deslizador:
/// exactamente UNA (la del grupo).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/ajustes.dart';
import 'package:ironbody_gym/ui/componentes.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'R3-AJ1 · «Tamaño de letra» cuelga de UNA sola '
      'Tarjeta (la del grupo)', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const AjustesScreen(),
    ));
    await jornadaDrenar(tester, vueltas: 6);
    await tester.enterText(
        find.widgetWithText(TextField, 'Buscar un ajuste…'),
        'Tamaño de letra');
    await jornadaDrenar(tester, vueltas: 6);

    final deslizador = find.byType(Slider);
    expect(deslizador, findsOneWidget);
    expect(
        find.ancestor(
            of: deslizador, matching: find.byType(Tarjeta)),
        findsOneWidget,
        reason: 'una sola Tarjeta sobre la fila: la del '
            'grupo «Apariencia»; la fila ya no trae la suya');
    // La fila sigue completa: rótulo y deslizador.
    expect(find.text('Tamaño de letra'), findsWidgets);
  });
}
