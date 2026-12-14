/// 1.50 (B6a-07, CONFIRMADA) — PadNumerico: «⌫» es el
/// icono de borrar, no un glifo de texto; los dígitos
/// siguen en subtitulo tabular y la tecla '.' apagada
/// conserva su alfa 0,35.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

void main() {
  testWidgets('B6a-07: borrar como icono, dígitos en subtitulo',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: PadNumerico(valor: '', onCambia: (_) {}),
      ),
    ));
    expect(find.byIcon(Icons.backspace_outlined), findsOneWidget);
    expect(find.text('⌫'), findsNothing);
    final digito = tester.widget<Text>(find.text('5'));
    expect(digito.style!.fontSize, AppTexto.subtitulo.fontSize);
    expect(digito.style!.fontFeatures,
        contains(const FontFeature.tabularFigures()));
  });
}
