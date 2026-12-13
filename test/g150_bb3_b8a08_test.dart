// 1.50 B8a-08: las filas del mapa de PuertaTodasSecciones
// abren el índice en su grupo (onGrupoTap con el índice),
// no son filas inertes dentro de una tarjeta que abre
// siempre en la cabecera. Widget a 384 dp.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/indice_secciones.dart';

void main() {
  testWidgets('tocar una fila del mapa llama onGrupoTap con su índice',
      (tester) async {
    tester.view.physicalSize = const Size(384, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    int? tocado;
    var tarjetaTocada = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PuertaTodasSecciones(
            onTap: () => tarjetaTocada = true,
            onGrupoTap: (gi) => tocado = gi,
          ),
        ),
      ),
    ));
    await tester.pump();
    // La primera fila de grupo del mapa.
    final grupos = gruposResueltosIndice();
    expect(grupos.length, greaterThan(1));
    await tester.tap(find.text(grupos[1].titulo).first);
    await tester.pump();
    expect(tocado, 1);
    expect(tarjetaTocada, isFalse);
  });
}
