/// 1.50 (B9b-13, CONFIRMADA) — ResumenDineroTresColumnas:
/// las cifras van con tabulares a una línea que escala;
/// «Completo» solo sin resto NI sobrante (un queda
/// negativo se pinta como su cifra); y la columna del
/// queda manda también cuando dice «Completo».
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/hoja_dinero.dart';

Widget _envolver(Widget w) => MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(body: w),
    );

void main() {
  testWidgets('B9b-13: sobrante no se disimula como Completo',
      (tester) async {
    await tester.pumpWidget(_envolver(
      const ResumenDineroTresColumnas(
        esperado: 1000,
        entregado: 1500,
        queda: -500,
        moneda: 'CUP',
      ),
    ));
    await tester.pump();
    expect(find.text('Completo'), findsNothing);
    expect(find.text('-500 CUP'), findsOneWidget);
  });

  testWidgets('B9b-13: completo exacto sí dice Completo y manda',
      (tester) async {
    await tester.pumpWidget(_envolver(
      const ResumenDineroTresColumnas(
        esperado: 1000,
        entregado: 1000,
        queda: 0,
        moneda: 'CUP',
      ),
    ));
    await tester.pump();
    final t = tester.widget<Text>(find.text('Completo'));
    expect(t.style?.fontWeight, FontWeight.w700);
  });

  testWidgets('B9b-13: las cifras llevan tabulares',
      (tester) async {
    await tester.pumpWidget(_envolver(
      const ResumenDineroTresColumnas(
        esperado: 1000,
        entregado: 400,
        queda: 600,
        moneda: 'CUP',
      ),
    ));
    await tester.pump();
    final cifra = tester.widget<Text>(find.text('1.000 CUP'));
    expect(cifra.style?.fontFeatures,
        contains(const FontFeature.tabularFigures()));
    expect(cifra.maxLines, 1);
  });
}
