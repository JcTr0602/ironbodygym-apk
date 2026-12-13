/// 1.50 (B6b-07, CONFIRMADA) — _decoracionCampo declara
/// label/hint/helper/error/suffix styles con su rol.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B6b-07: el kit de campos declara sus estilos',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: CampoTexto(etiqueta: 'Nombre', icono: Icons.person_rounded),
      ),
    ));
    final deco = tester.widget<TextField>(find.byType(TextField)).decoration!;
    expect(deco.labelStyle!.fontSize, AppTexto.cuerpo.fontSize);
    expect(deco.hintStyle!.fontSize, AppTexto.secundario.fontSize);
    expect(deco.helperStyle!.fontSize, AppTexto.metadato.fontSize);
    expect(deco.errorStyle!.fontSize, AppTexto.metadato.fontSize);
    expect(deco.suffixStyle!.fontSize, AppTexto.secundario.fontSize);
  });
}
