/// 1.50 (B9b-04, CONFIRMADA) — el campo de fecha del
/// gasto lleva la misma piel que el del cobro (caja con
/// borde, calendario y lápiz), no un ListTile con chevron.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/dialogo_gasto.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B9b-04: fecha del gasto con la piel del cobro',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(body: DialogoAgregarGasto()),
    ));
    await tester.pump();
    expect(find.byIcon(Icons.edit_rounded), findsOneWidget);
    expect(find.byIcon(Icons.calendar_today_rounded),
        findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded),
        findsNothing);
    expect(find.textContaining('Fecha:'), findsOneWidget);
  });
}
