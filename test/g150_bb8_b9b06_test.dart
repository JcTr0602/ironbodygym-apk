/// 1.50 (B9b-06, CONFIRMADA) — si el espejo de
/// congelaciones no se pudo verificar Y el cliente consta
/// congelado por el legado, hay UNA sola confirmación que
/// dice los dos hechos, no dos «Cobrar de todos modos»
/// seguidos. (Sin BD en el test, la lectura del espejo
/// falla: pausa sin verificar.)
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/dialogo_pago.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B9b-06: una sola confirmación combinada',
      (tester) async {
    bool? resultado;
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async {
              resultado = await confirmarCobroEnCongelacion(ctx, {
                'id': 10,
                'nombre': 'Cliente 10',
                'estado': 'congelado',
              });
            },
            child: const Text('cobrar'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('cobrar'));
    await tester.pumpAndSettle();
    // Un solo diálogo, el combinado.
    expect(find.text('Cliente en congelación, sin verificar'),
        findsOneWidget);
    expect(find.text('Congelación sin verificar'), findsNothing);
    expect(find.text('Cliente en congelación'), findsNothing);
    expect(find.text('Cobrar de todos modos'), findsOneWidget);
    // Al aceptar, no aparece un segundo diálogo.
    await tester.tap(find.text('Cobrar de todos modos'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(resultado, isTrue);
  });
}
