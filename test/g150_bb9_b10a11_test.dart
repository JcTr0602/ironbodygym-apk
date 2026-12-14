/// 1.50 (B10a-11, MATIZADA) — en TarjetaDecision el
/// blanco de la pulsación larga es la tarjeta entera
/// (el GestureDetector la envuelve; el círculo de 18 dp
/// es el signo pintado desde F2S-14, no el blanco), y
/// ahora la pulsación larga también se OFRECE como
/// acción semántica: quien navega sin gesto puede
/// dispararla.
library;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';

void main() {
  testWidgets(
      'B10a-11: la tarjeta ofrece la acción semántica de pulsación larga',
      (tester) async {
    final handle = tester.ensureSemantics();
    var largas = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TarjetaDecision(
          icono: Icons.person_rounded,
          titulo: 'Cliente',
          chipEstado: const ChipEstado(
              texto: 'Activo', significado: SignificadoChip.exito),
          onTap: () {},
          onLongPress: () => largas++,
        ),
      ),
    ));
    await tester.pump();
    final nodo = tester.getSemantics(find.byType(TarjetaDecision));
    expect(
        nodo.getSemanticsData().hasAction(SemanticsAction.longPress),
        isTrue);
    // Y el gesto físico sigue cubriendo la tarjeta
    // entera, no solo el círculo indicador.
    await tester.longPress(find.byType(TarjetaDecision));
    await tester.pump();
    expect(largas, 1);
    handle.dispose();
  });
}
