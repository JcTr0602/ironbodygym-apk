/// 1.50 (B9b-10, MATIZADA) — la ambigüedad «1.500» del
/// gasto enseña las dos lecturas con el formato de la
/// casa (fmtMonto: «1,5» frente a «1.500», no dos
/// toStringAsFixed casi idénticos) y un «Cancelar»
/// visible. La pregunta vive extraída en
/// preguntarLecturaAmbiguaGasto (el pad actual topa a 2
/// decimales: la guarda es de la cadena de guardado).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/dialogo_gasto.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B9b-10: ambigüedad con formato y Cancelar',
      (tester) async {
    double? elegido = 999;
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async {
              elegido = await preguntarLecturaAmbiguaGasto(ctx,
                  crudo: '1.500', comoDecimal: 1.5, comoMiles: 1500);
            },
            child: const Text('abrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.text('¿Cuánto es?'), findsOneWidget);
    expect(find.text('1,5 CUP'), findsOneWidget);
    expect(find.text('1.500 CUP'), findsOneWidget);
    expect(find.textContaining('1,5 CUP o'), findsOneWidget);
    // Cancelar visible y funcional: devuelve null.
    await tester
        .tap(find.widgetWithText(BotonSecundario, 'Cancelar'));
    await tester.pumpAndSettle();
    expect(elegido, isNull);
    // Y elegir la lectura de miles devuelve 1500.
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.500 CUP'));
    await tester.pumpAndSettle();
    expect(elegido, 1500);
  });
}
