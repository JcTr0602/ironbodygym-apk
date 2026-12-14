/// 1.50 (B9a-11, CONFIRMADA) — el spinner de
/// FilaVerificandoFicha declara el color de la casa (rol
/// de texto naranja por brillo); no hereda el primary
/// cobalto del esquema.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B9a-11: spinner con color de marca', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: FilaVerificandoFicha(texto: 'Verificando…'),
      ),
    ));
    await tester.pump();
    final ctx = tester.element(find.byType(FilaVerificandoFicha));
    final spinner = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator));
    expect(spinner.color, AppColores.textoNaranja(ctx));
    expect(spinner.color,
        isNot(Theme.of(ctx).colorScheme.primary));
  });
}
