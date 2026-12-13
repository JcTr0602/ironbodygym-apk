/// 1.50 (B6b-05, CONFIRMADA) — FranjaResumenLista y el
/// panel de EncabezadoSeccion separan principal/derecha
/// con un hueco sm declarado; la franja respira abajo sm.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B6b-05: hueco sm entre principal y secundario',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: FranjaResumenLista(
            principal: 'Total', secundario: 'hace 2 min'),
      ),
    ));
    final huecos = tester
        .widgetList<SizedBox>(find.byType(SizedBox))
        .where((b) => b.width == AppEspacio.sm)
        .length;
    expect(huecos, greaterThanOrEqualTo(1));
    final padding = tester
        .widget<Padding>(find
            .ancestor(
                of: find.text('Total'), matching: find.byType(Padding))
            .first)
        .padding as EdgeInsets;
    expect(padding.bottom, AppEspacio.sm);
  });
}
