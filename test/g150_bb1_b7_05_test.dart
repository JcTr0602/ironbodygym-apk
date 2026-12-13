// 1.50 B7-05: Salud carga con esqueleto; VistaFuente admite
// esqueleto por fuente; «sincronización» en vez de «sync».
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/carga_honesta.dart';
import 'package:ironbody_gym/ui/carga_honesta_widgets.dart';
import 'package:ironbody_gym/ui/skeleton.dart';

void main() {
  test('salud usa SkeletonSaludSync y no el spinner de cuerpo', () {
    final s = File('lib/ui/salud_sync_screen.dart').readAsStringSync();
    expect(s, contains('const SkeletonSaludSync()'));
    expect(s, isNot(contains("EstadoCargando(texto: 'Leyendo")));
    expect(s, contains('No se pudo leer la salud de la sincronización'));
  });

  testWidgets('SkeletonSaludSync monta a 384 dp sin error', (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: SkeletonSaludSync()),
    ));
    expect(tester.takeException(), isNull);
  });

  testWidgets('VistaFuente pinta el esqueleto dado en carga sin dato',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: VistaFuente<int>(
          estado: EstadoFuente<int>.cargando(),
          esqueleto: const Text('ESQUELETO-PROPIO'),
          conDatos: (v) => Text('dato $v'),
        ),
      ),
    ));
    expect(find.text('ESQUELETO-PROPIO'), findsOneWidget);
  });
}
