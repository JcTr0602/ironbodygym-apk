/// 1.50 (B10a-08, MATIZADA) — el ojo de CampoTexto
/// (mostrar/ocultar) declara su suelo de 48 en el
/// widget; el tooltip ya existía y se conserva.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';

void main() {
  testWidgets('B10a-08: el ojo declara 48×48 y conserva su tooltip',
      (tester) async {
    final ctrl = TextEditingController(text: 'secreto');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CampoTexto(
          controller: ctrl,
          etiqueta: 'PIN',
          obscure: true,
        ),
      ),
    ));
    await tester.pump();
    expect(find.byTooltip('Mostrar'), findsOneWidget);
    final ojo =
        find.widgetWithIcon(IconButton, Icons.visibility_rounded);
    expect(ojo, findsOneWidget);
    final boton = tester.widget<IconButton>(ojo);
    expect(boton.constraints!.minWidth, 48);
    expect(boton.constraints!.minHeight, 48);
    // Y sigue funcionando: tocarlo revela el texto.
    await tester.tap(ojo);
    await tester.pump();
    expect(find.byTooltip('Ocultar'), findsOneWidget);
  });
}
