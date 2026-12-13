/// 1.50 (B6a-10, CONFIRMADA) — la hoja de monto titula
/// en titulo (18), como su hermana confirmarDeslizando.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

void main() {
  testWidgets('B6a-10: título de la hoja en titulo', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () => mostrarHojaMontoPad(ctx,
                titulo: 'Importe del cobro', valorInicial: '100'),
            child: const Text('Abrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    final t = tester.widget<Text>(find.text('Importe del cobro'));
    expect(t.style!.fontSize, AppTexto.titulo.fontSize);
  });
}
