/// 1.50 (B9b-07, CONFIRMADA) — el diálogo «Agregar
/// teléfono» vive en la cáscara de la casa (DialogoApp)
/// con los botones de la casa; la validación sigue dentro
/// y lo tecleado no se pierde.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/dialogo_telefono.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B9b-07: teléfono en DialogoApp', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () =>
                dialogoAgregarTelefono(ctx, clienteId: 10),
            child: const Text('abrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.byType(DialogoApp), findsOneWidget);
    expect(find.text('Agregar teléfono'), findsOneWidget);
    expect(find.widgetWithText(BotonSecundario, 'Cancelar'),
        findsOneWidget);
    expect(find.widgetWithText(BotonPrimario, 'Guardar'),
        findsOneWidget);
    // Número inválido: el error vive dentro del diálogo.
    await tester.enterText(find.byType(TextField), '123');
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Teléfono inválido'),
        findsOneWidget);
    expect(find.byType(DialogoApp), findsOneWidget);
  });
}
