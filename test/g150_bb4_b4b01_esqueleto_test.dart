/// 1.50 (B4b-01): el esqueleto de «Pagaron este mes» tiene
/// la forma de sus filas y se pinta a 384 dp sin desbordar.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/skeleton.dart';

void main() {
  testWidgets('SkeletonPagaronMes a 384 dp', (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(body: SkeletonPagaronMes(items: 4)),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(SkeletonPagaronMes), findsOneWidget);
    expect(find.byType(BloqueEsqueleto), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
