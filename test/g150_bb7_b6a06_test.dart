/// 1.50 (B6a-06, MATIZADA) — en la hoja de monto, el
/// sufijo respira del importe (hueco xs) y las etiquetas
/// de los rápidos llevan estilo propio con tabulares.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

void main() {
  testWidgets('B6a-06: sufijo con aire y rápidos con estilo',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () => mostrarHojaMontoPad(ctx,
                titulo: 'Importe',
                valorInicial: '100',
                sufijo: 'CUP',
                rapidos: const [
                  (etiqueta: '200', valor: '200'),
                ]),
            child: const Text('Abrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    expect(find.text('CUP'), findsOneWidget);
    final rapido = tester.widget<Text>(find.text('200'));
    expect(rapido.style, isNotNull);
    expect(rapido.style!.fontFeatures,
        contains(const FontFeature.tabularFigures()));
  });
}
