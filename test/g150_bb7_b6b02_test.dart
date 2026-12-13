/// 1.50 (B6b-02, CONFIRMADA) — ErrorInline y los avisos
/// de carnet suben de metadato (12) a secundario (13):
/// son avisos que deciden un guardado.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B6b-02: ErrorInline y AvisoCarnet en secundario',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: Column(children: [
          ErrorInline('Falta el nombre'),
          AvisoFechaCarnet(),
        ]),
      ),
    ));
    final err = tester.widget<Text>(find.text('Falta el nombre'));
    expect(err.style!.fontSize, AppTexto.secundario.fontSize);
    final aviso = tester.widget<Text>(find.textContaining('Esa fecha'));
    expect(aviso.style!.fontSize, AppTexto.secundario.fontSize);
  });
}
