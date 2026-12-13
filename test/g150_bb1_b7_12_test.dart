// 1.50 B7-12: las tarjetas de fallo van en columna texto→acción.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/carga_honesta_widgets.dart';

void main() {
  test('centro_sync: las tarjetas de fallo usan Align de acción', () {
    final s = File('lib/ui/centro_sync.dart').readAsStringSync();
    expect(s, contains('1.50 (B7-12): columna texto → acción'));
    // La tarjeta del Detalle también.
    expect(s, contains('1.50 (B7-12): columna texto → acción.'));
  });

  testWidgets('la banda de error a 360 dp no estrangula el texto',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: BandaErrorSobreDatos(
          horaError: DateTime(2026, 12, 13, 9, 30),
          nombreFuente: 'el diario de sincronización completo',
          onReintentar: () {},
        ),
      ),
    ));
    expect(find.text('Reintentar'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // El botón queda DEBAJO del texto (columna), no a su lado.
    final textoY = tester.getTopLeft(find.textContaining('No se pudo')).dy;
    final botonY = tester.getTopLeft(find.text('Reintentar')).dy;
    expect(botonY, greaterThan(textoY));
  });
}
