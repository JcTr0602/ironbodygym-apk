/// 1.50 (B6b-10, MATIZADA) — el diálogo «Ir a un mes»:
/// chips con área táctil padded (48 dp) y el año en
/// subtitulo, no en el rol del título del diálogo.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B6b-10: chips padded y año en subtitulo', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: SelectorMes(
          pref: '2026-09',
          prefMaximo: '2026-12',
          onCambio: (_) {},
        ),
      ),
    ));
    await tester.tap(find.text('Septiembre de 2026'));
    await tester.pumpAndSettle();
    expect(find.text('Ir a un mes'), findsOneWidget);
    final chip = tester.widget<ChoiceChip>(find.byType(ChoiceChip).first);
    expect(chip.materialTapTargetSize, MaterialTapTargetSize.padded);
    final ano = tester.widget<Text>(find.text('2026'));
    expect(ano.style!.fontSize, AppTexto.subtitulo.fontSize);
  });
}
