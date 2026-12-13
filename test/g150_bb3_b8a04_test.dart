// 1.50 B8a-04: appBarIron admite rutaPadre (título en
// dos líneas con su origen) y lo usan el Hub de Turnos y
// el Índice de secciones. Widget a 384 dp.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/app_bar.dart';

void main() {
  testWidgets('appBarIron con rutaPadre pinta padre y título',
      (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        appBar: appBarIron('Turnos de hoy', rutaPadre: 'Mostrador'),
        body: const SizedBox.shrink(),
      ),
    ));
    await tester.pump();
    expect(find.text('Mostrador'), findsOneWidget);
    expect(find.text('Turnos de hoy'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('appBarIron sin rutaPadre es el título de siempre',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        appBar: appBarIron('Ajustes'),
        body: const SizedBox.shrink(),
      ),
    ));
    await tester.pump();
    expect(find.text('Ajustes'), findsOneWidget);
  });
}
