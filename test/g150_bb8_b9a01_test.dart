/// 1.50 (B9a-01, CONFIRMADA) — en el diálogo de eliminar
/// cliente, el botón de peligro nombra la consecuencia
/// del modo elegido (F3B-24), no un «Continuar» genérico,
/// y el icono del título lleva su color de error.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B9a-01: el botón de peligro dice el modo',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => elegirModoEliminacion(ctx,
                titulo: 'Eliminar a Ana'),
            child: const Text('abrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    // Modo por defecto: conservar.
    expect(find.text('Eliminar conservando'), findsOneWidget);
    expect(find.text('Continuar'), findsNothing);
    // Al elegir «Eliminar todo», el botón cambia con él.
    await tester.tap(find.text('Eliminar todo'));
    await tester.pumpAndSettle();
    expect(find.text('Eliminar todo'), findsNWidgets(2));
    // El icono del título va en color de error, no gris.
    final icono = tester.widget<Icon>(
        find.byIcon(Icons.warning_amber_rounded));
    expect(icono.color, AppColores.error);
  });
}
