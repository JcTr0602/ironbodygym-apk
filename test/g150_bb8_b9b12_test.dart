/// 1.50 (B9b-12, CONFIRMADA) — una hoja sin pie pero con
/// errorPie/estadoPie enseña su línea de estado: el error
/// no se pierde en silencio por no haber pie.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/hoja_accion.dart';
import 'package:ironbody_gym/ui/transversales.dart';

void main() {
  testWidgets('B9b-12: errorPie sin pie se pinta',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: HojaAccion(
          titulo: 'Hoja simple',
          cuerpo: Text('cuerpo'),
          errorPie: 'Falta el importe',
        ),
      ),
    ));
    await tester.pump();
    expect(find.byType(ResumenVivoPie), findsOneWidget);
    expect(find.text('Falta el importe'), findsOneWidget);
  });

  testWidgets('B9b-12: sin pie ni estado, no hay línea',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: HojaAccion(
          titulo: 'Hoja simple',
          cuerpo: Text('cuerpo'),
        ),
      ),
    ));
    await tester.pump();
    expect(find.byType(ResumenVivoPie), findsNothing);
  });
}
