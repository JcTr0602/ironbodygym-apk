// 1.50 B7-07: esqueletos que espejan el Centro y el Detalle.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/skeleton.dart';

void main() {
  test('el Centro y el Detalle usan su esqueleto espejo', () {
    final s = File('lib/ui/centro_sync.dart').readAsStringSync();
    expect(s, contains('child: SkeletonCentroSync()'));
    expect(s, contains('child: SkeletonDetalleCorridaSync()'));
    expect(s, isNot(contains('SkeletonLista(items: 5)')));
  });

  testWidgets('ambos esqueletos montan a 384 dp sin error', (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Column(children: [
            SkeletonCentroSync(),
            SkeletonDetalleCorridaSync(),
          ]),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
  });
}
