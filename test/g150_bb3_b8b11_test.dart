// 1.50 B8b-11: _ir() lleva guarda de reentrada síncrona
// y el Dock pinta la inelegibilidad conocida (candado +
// «Sin permiso», pastilla sin toque) para Servicio e
// Inscribir cuando la foto de permisos cargada deniega.
// Widget del Dock a 384 dp.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/marco.dart';

void main() {
  test('_ir tiene guarda _navegando y el Dock recibe el bloqueo', () {
    final s = File('lib/ui/home.dart').readAsStringSync();
    expect(s, contains('bool _navegando = false;'));
    expect(s, contains('if (_navegando) return;'));
    expect(s, contains('servicioSinPermiso: !esDueno &&'));
    expect(s, contains('inscribirSinPermiso: !esDueno &&'));
  });

  testWidgets('Dock con servicioSinPermiso: candado y pastilla muerta',
      (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    var toques = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DockMostrador(
          esDueno: false,
          onCobrar: () {},
          onServicio: () => toques++,
          onPase: () {},
          onInscribir: () {},
          servicioSinPermiso: true,
        ),
      ),
    ));
    await tester.pump();
    expect(find.text('Sin permiso'), findsOneWidget);
    expect(find.byIcon(Icons.lock_rounded), findsOneWidget);
    await tester.tap(find.text('Servicio'));
    await tester.pump();
    expect(toques, 0);
    expect(tester.takeException(), isNull);
  });
}
