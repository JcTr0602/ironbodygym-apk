/// 1.50 (B6a-09, CONFIRMADA) — el texto del sello de
/// veredicto va a 1 línea con elipsis.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

void main() {
  testWidgets('B6a-09: sello a una línea', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: SelloVeredicto(
          texto: 'Verificada por el staff del gimnasio',
          significado: SignificadoSello.confirmado,
        ),
      ),
    ));
    final t = tester.widget<Text>(
        find.text('VERIFICADA POR EL STAFF DEL GIMNASIO'));
    expect(t.maxLines, 1);
    expect(t.overflow, TextOverflow.ellipsis);
  });
}
