/// 1.50 (B10a-06, MATIZADA) — los dos iconos de
/// CampoFecha (limpiar / elegir) declaran su suelo de
/// 48 y su aire (sm) en el widget: dos blancos legibles,
/// no dos glifos de 24 pegados a merced del framework.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';

void main() {
  testWidgets('B10a-06: limpiar y elegir miden 48 con aire entre ellos',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CampoFecha(
          valor: DateTime(2026, 12, 1),
          etiqueta: 'Fecha',
          onCambio: (_) {},
        ),
      ),
    ));
    await tester.pump();
    expect(find.byTooltip('Limpiar fecha'), findsOneWidget);
    expect(find.byTooltip('Elegir fecha'), findsOneWidget);
    final limpiar =
        find.widgetWithIcon(IconButton, Icons.close_rounded);
    final elegir =
        find.widgetWithIcon(IconButton, Icons.calendar_month_rounded);
    expect(limpiar, findsOneWidget);
    expect(elegir, findsOneWidget);
    for (final f in [limpiar, elegir]) {
      final boton = tester.widget<IconButton>(f);
      expect(boton.constraints!.minWidth, 48);
      expect(boton.constraints!.minHeight, 48);
    }
    final hueco = tester.getTopLeft(elegir).dx -
        tester.getTopRight(limpiar).dx;
    expect(hueco, greaterThanOrEqualTo(8));
  });
}
