/// corr139-g6 — Correcciones adjudicadas de la oleada
/// Gestión 1.39, zona ACCESO/CANDADO (ítems 37–44 del
/// consolidado ADJUDICACION_OLEADA_GESTION.md; detalle en
/// g06_acceso_candado/ADJUDICACION_G6.md).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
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

  testWidgets(
      'nº38 · signOut sin servidor: termina acotado y la '
      'sesión local queda cerrada', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    expect(AuthService().session, isNotNull);
    final reloj = Stopwatch()..start();
    await tester.runAsync(() => AuthService().signOut());
    reloj.stop();
    expect(AuthService().session, isNull,
        reason: 'aunque el servidor no responda (127.0.0.1:9), '
            'el cierre local se completa por el respaldo');
    expect(reloj.elapsed, lessThan(const Duration(seconds: 30)),
        reason: 'reintento acotado con timeout: el cierre no '
            'queda esperando al servidor para siempre');
  });
}
