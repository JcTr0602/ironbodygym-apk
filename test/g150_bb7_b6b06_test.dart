/// 1.50 (B6b-06, MATIZADA) — con ambos contextos, el
/// secundario se apila BAJO el principal (no compiten en
/// la misma fila a 360 dp); el chip no se mueve.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B6b-06: contexto secundario apilado', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: TarjetaDecision(
          icono: Icons.person_rounded,
          titulo: 'Ana',
          chipEstado: ChipEstado(
              texto: 'Al día', significado: SignificadoChip.exito),
          contexto: 'Contexto principal largo',
          contextoSecundario: 'Contexto secundario largo',
        ),
      ),
    ));
    final y1 = tester.getTopLeft(find.text('Contexto principal largo')).dy;
    final y2 =
        tester.getTopLeft(find.text('Contexto secundario largo')).dy;
    expect(y2, greaterThan(y1));
  });
}
