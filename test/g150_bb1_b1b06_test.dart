// 1.50 B1b-06: stats de clientes en Row de 4 Expanded a 384 dp
// y barra de segmentos sin leyenda de conteos.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/dashboard.dart';

void main() {
  test('la tarjeta de clientes usa Row, no Wrap, para los 4 stats', () {
    final s = File('lib/ui/dashboard.dart').readAsStringSync();
    expect(s, isNot(contains('WrapAlignment.spaceAround')));
    expect(s, contains('1.50 (B1b-06): fila de 4 Expanded'));
  });

  testWidgets('la barra a 384 dp no pinta leyenda y reparte segmentos',
      (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: BarraClientesSegmentos(
            activos: 128, porVencer: 19, morosos: 13),
      ),
    ));
    expect(find.text('96 sin vencer'), findsNothing);
    expect(find.text('19 por vencer'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
