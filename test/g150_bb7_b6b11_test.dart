/// 1.50 (B6b-11, CONFIRMADA) — el concepto de FilaLibro
/// elide a 2 líneas; el monto nunca elide (F2S-10). El
/// detalle ya respira con su hueco desde B5b-19.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B6b-11: concepto con tope de 2 líneas', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: FilaLibro(
          concepto: 'Un concepto larguísimo de libro diario',
          detalle: 'detalle',
          monto: '3.000',
        ),
      ),
    ));
    final concepto =
        tester.widget<Text>(find.text('Un concepto larguísimo de libro diario'));
    expect(concepto.maxLines, 2);
    expect(concepto.overflow, TextOverflow.ellipsis);
    final monto = tester.widget<Text>(find.text('3.000'));
    expect(monto.softWrap, isFalse);
  });
}
