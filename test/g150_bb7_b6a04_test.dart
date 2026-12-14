/// 1.50 (B6a-04, MATIZADA) — el rótulo de DeslizarConfirmar
/// sube a subtitulo y reserva la zona del pulgar; el
/// suelo de opacidad 0,4 de F2S-05 se queda.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

void main() {
  testWidgets('B6a-04: rótulo en subtitulo tras el pulgar',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: DeslizarConfirmar(
          texto: 'Desliza para confirmar',
          textoConfirmando: 'Confirmando…',
          habilitado: true,
          onConfirmar: () {},
        ),
      ),
    ));
    await tester.pump();
    final t = tester.widget<Text>(find.text('Desliza para confirmar'));
    expect(t.style!.fontSize, AppTexto.subtitulo.fontSize);
    // El pulgar ocupa 56 dp a la izquierda: el rótulo
    // empieza a la derecha de esa zona.
    final x = tester.getTopLeft(find.text('Desliza para confirmar')).dx;
    expect(x, greaterThanOrEqualTo(56));
  });
}
