/// 1.50 (B10a-01, CONFIRMADA) — el PadNumerico sube su
/// tecla útil de 48 a 56 dp y, sin decimales, la tecla
/// del punto ya no ocupa apagada un cuarto de la fila:
/// su hueco lo hereda «⌫» ancha (flex 2).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

void main() {
  Future<void> montar(WidgetTester tester, {required bool decimales}) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PadNumerico(
          valor: '',
          decimales: decimales,
          onCambia: (_) {},
        ),
      ),
    ));
    await tester.pump();
  }

  testWidgets('B10a-01: tecla útil de 56 dp', (tester) async {
    await montar(tester, decimales: true);
    final tecla5 = find.byKey(const ValueKey('pad-5'));
    expect(tecla5, findsOneWidget);
    expect(tester.getSize(tecla5).height, 56);
  });

  testWidgets('B10a-01: con decimales, la fila baja lleva punto y borrar',
      (tester) async {
    await montar(tester, decimales: true);
    expect(find.byKey(const ValueKey('pad-.')), findsOneWidget);
    expect(find.byKey(const ValueKey('pad-⌫')), findsOneWidget);
    // Con punto presente, «⌫» conserva su ancho normal (≈ el de «0»).
    final anchoBorrar = tester.getSize(find.byKey(const ValueKey('pad-⌫'))).width;
    final anchoCero = tester.getSize(find.byKey(const ValueKey('pad-0'))).width;
    expect((anchoBorrar - anchoCero).abs(), lessThan(1.5));
  });

  testWidgets(
      'B10a-01: sin decimales no hay tecla de punto y «⌫» es ancha',
      (tester) async {
    await montar(tester, decimales: false);
    expect(find.byKey(const ValueKey('pad-.')), findsNothing);
    final anchoBorrar = tester.getSize(find.byKey(const ValueKey('pad-⌫'))).width;
    final anchoCero = tester.getSize(find.byKey(const ValueKey('pad-0'))).width;
    // flex 2 frente a flex 1: el doble, salvo el padding de celda.
    expect(anchoBorrar, greaterThan(anchoCero * 1.8));
  });
}
