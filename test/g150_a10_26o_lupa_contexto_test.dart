/// A10-26·o (Gestión 1.50) — `abrirFuncionLupa` no navega
/// con un contexto ya desmontado (el llamador pudo await
/// antes de resolver el destino): devuelve el futuro vacío
/// sin tocar el Navigator. Con contexto vivo, el destino
/// se empuja como siempre.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/cumpleanos.dart';
import 'package:ironbody_gym/ui/lupa_universal.dart';

void main() {
  testWidgets('A10-26·o · contexto muerto: no navega ni lanza',
      (tester) async {
    late BuildContext capturado;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (ctx) {
        capturado = ctx;
        return const SizedBox();
      }),
    ));
    // Se desmonta el árbol dueño del contexto capturado.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    expect(capturado.mounted, isFalse);
    await abrirFuncionLupa(capturado, 'cumpleanos');
    await tester.pump();
    expect(find.byType(CumpleanosScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A10-26·o · contexto vivo: el destino se abre',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () =>
                  abrirFuncionLupa(ctx, 'cumpleanos', cerrarActual: false),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // El destino se empujó sobre la raíz.
    expect(find.byType(CumpleanosScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
