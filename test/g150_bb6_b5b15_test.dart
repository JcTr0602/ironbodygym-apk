/// 1.50 (B5b-15, MATIZADA) — el kit de campos cierra su
/// raíz con B5a-06: _decoracionCampo rellena con la
/// superficie HUNDIDA (antes superficie(context), el
/// mismo rol que la tarjeta), declara disabledBorder y
/// prefixIconColor, y el texto del campo de solo lectura
/// baja al secundario (F2S-07 ya hundía su relleno; su
/// texto quedaba en el rol pleno).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('CampoTexto: relleno hundido y borde deshabilitado',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: CampoTexto(etiqueta: 'Nombre', icono: Icons.person_rounded),
      ),
    ));
    final campo = tester.widget<TextField>(find.byType(TextField));
    final deco = campo.decoration!;
    expect(deco.fillColor, AppColores.superficieHundidaTacticaOscuro);
    expect(deco.disabledBorder, isNotNull);
    expect(deco.prefixIconColor, AppColores.textoSecundarioOscuro);
  });

  testWidgets('solo lectura: el texto baja al secundario',
      (tester) async {
    final ctrl = TextEditingController(text: 'Ana');
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: CampoTexto(controller: ctrl, soloLectura: true),
      ),
    ));
    final campo = tester.widget<TextField>(find.byType(TextField));
    expect(campo.style!.color, AppColores.textoSecundarioOscuro);
    // Y su relleno sigue hundido (F2S-07).
    expect(campo.decoration!.fillColor,
        AppColores.superficieHundidaTacticaOscuro);
  });
}
