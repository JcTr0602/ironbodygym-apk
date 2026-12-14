/// 1.50 (B6a-05, MATIZADA) — CampoMontoPad: la frase va
/// a 1 línea con elipsis y el sufijo lleva estilo propio.
/// El cambio de escala vacío/relleno NO se toca: es
/// deliberado (136-361), consta en el informe.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

void main() {
  testWidgets('B6a-05: frase a 1 línea y sufijo con estilo',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: CampoMontoPad(
          etiqueta: 'Importe',
          valor: '',
          sufijo: 'CUP',
          onTap: () {},
        ),
      ),
    ));
    final frase =
        tester.widget<Text>(find.text('Toca para escribir el importe'));
    expect(frase.maxLines, 1);
    expect(frase.overflow, TextOverflow.ellipsis);
    final deco = tester
        .widget<InputDecorator>(find.byType(InputDecorator))
        .decoration;
    expect(deco.suffixStyle, isNotNull);
    expect(deco.suffixStyle!.fontSize, AppTexto.secundario.fontSize);
  });
}
