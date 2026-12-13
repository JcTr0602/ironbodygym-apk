/// 1.50 (B6b-08, MATIZADA) — el rótulo del botón lleva su
/// rol propio (subtitulo) en el propio Text, no solo el
/// heredado del tema de la variante.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B6b-08: rótulo de BotonPrimario con rol propio',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: BotonPrimario(texto: 'Cobrar', onPressed: () {}),
      ),
    ));
    final t = tester.widget<Text>(find.text('Cobrar'));
    expect(t.style, isNotNull);
    expect(t.style!.fontSize, AppTexto.subtitulo.fontSize);
  });
}
