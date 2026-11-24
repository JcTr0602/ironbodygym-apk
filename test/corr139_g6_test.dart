/// corr139-g6 — Correcciones adjudicadas de la oleada
/// Gestión 1.39, zona ACCESO/CANDADO (ítems 37–44 del
/// consolidado ADJUDICACION_OLEADA_GESTION.md; detalle en
/// g06_acceso_candado/ADJUDICACION_G6.md).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:ironbody_gym/ui/pin_lock.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(jornadaSetUpAll);

  testWidgets(
      'nº37 · doble toque en «Olvidé mi PIN»: un solo diálogo '
      'de confirmación', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      final perfil = PerfilService.instance;
      await perfil.setPinHash(await perfil.hashPinNuevo('1234'));
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: PinLockScreen()));
    await jornadaDrenar(tester, vueltas: 6);
    await jornadaEsperar(tester, find.text('Olvidé mi PIN'));

    // Dos toques seguidos, sin drenar entre ellos: el segundo
    // cae dentro de la ventana del aviso previo a la purga.
    await tester.tap(find.text('Olvidé mi PIN'));
    await tester.tap(find.text('Olvidé mi PIN'),
        warnIfMissed: false);
    await jornadaDrenar(tester, vueltas: 8);
    await jornadaEsperar(tester, find.text('Cerrar sesión'));
    expect(find.text('Cerrar sesión'), findsOneWidget,
        reason: 'la guarda anti-doble-toque impide apilar dos '
            'diálogos de confirmación');
    expect(find.textContaining('necesitarás tu contraseña'),
        findsOneWidget);
  });
}
