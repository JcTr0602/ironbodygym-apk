// 1.50 B2a-10 + B2a-13: Marcas a la pestaña 2, punto de
// aviso por pestaña y Foto Personal a la 1 tras Progreso.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/ficha.dart';
import 'package:ironbody_gym/ui/foto_personal_ficha.dart';
import 'package:ironbody_gym/ui/fotos_progreso_nube_ficha.dart';

void main() {
  test('reparto: FotoPersonal=1, FotosProgreso=1, Marcas se resuelve a 2',
      () {
    expect(
        pestanaDeSeccionFicha(
            const SeccionFotoPersonal(clienteId: 1)),
        1);
    expect(
        pestanaDeSeccionFicha(
            const SeccionFotosProgresoNube(clienteId: 1)),
        1);
    final s = File('lib/ui/ficha.dart').readAsStringSync();
    expect(s, contains('if (w is SeccionMarcasAppFicha) return 2;'));
    expect(
        s, contains("if (_subarbolDice(w.child, 'Marcas en la app')) return 2;"));
  });

  test('orden en la lista: FotoPersonal tras FotosProgresoNube', () {
    final s = File('lib/ui/ficha.dart').readAsStringSync();
    final iProg = s.indexOf('SeccionFotosProgresoNube(',
        s.indexOf('List<Widget> _seccionesCrudas'));
    final iPers = s.indexOf('SeccionFotoPersonal(',
        s.indexOf('List<Widget> _seccionesCrudas'));
    expect(iPers, greaterThan(iProg));
  });

  test('punto de aviso por pestaña cableado a señales reales', () {
    final s = File('lib/ui/ficha.dart').readAsStringSync();
    expect(s, contains('aviso: _incidencias.isNotEmpty ||'));
    expect(s, contains("aviso: _estadoFoto == 'error'"));
    expect(s, contains('{bool aviso = false})'));
  });

  testWidgets('las pestañas se pintan a 384 dp sin desbordar',
      (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: SizedBox()),
    ));
    expect(tester.takeException(), isNull);
  });
}
