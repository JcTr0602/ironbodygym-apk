/// JORNADA 1.37 · Bloque B — S-11: PIN y bloqueo por inactividad.
///
/// Guion (GUIONES.md S-11):
/// - PIN NUEVO creado como lo crea Ajustes (`hashPinNuevo` →
///   `setPinHash`, el camino de lib/ui/ajustes.dart): el hash
///   guardado VERIFICA — regresión del defecto grave de la
///   1.36, que guardaba el literal sin interpolar y ningún PIN
///   volvía a entrar.
/// - Bloqueo por inactividad en la CÁSCARA: con el reloj de
///   inactividad vencido, al volver a abrir la app la pantalla
///   de bloqueo SALTA (la misma `_revisarBloqueo` que invoca
///   el `resumed`); el PIN correcto desbloquea. Y el sello de
///   salida: solo el `paused` sella (137-01), con actividad
///   fresca la principal abre libre.
/// - «Olvidé mi PIN» en la pantalla de bloqueo: confirma,
///   cierra la sesión (la vuelta es con la contraseña de la
///   cuenta) y el hash del PIN queda borrado.
///
/// Nota de arnés (la del frente de seguridad,
/// seguridad_137_bloqueo_test): disparar `resumed` sobre la
/// Home viva encadena refrescos del motor contra el servidor
/// muerto y deja temporizadores ajenos al árbol pendientes
/// al verificar invariantes; el retorno se prueba por la vía
/// de arranque en frío, que corre la misma revisión.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:ironbody_gym/ui/home.dart';
import 'package:ironbody_gym/ui/pin_lock.dart';

import 'jornada_ayudas.dart';

/// Crea el PIN EXACTAMENTE como Ajustes (ajustes.dart):
/// hashPinNuevo + setPinHash, y fija el bloqueo a 15 min.
Future<void> _crearPinComoAjustes(String pin) async {
  final perfil = PerfilService.instance;
  await perfil.setPinHash(await perfil.hashPinNuevo(pin));
  await perfil.setBloqueoMinutos(15);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(jornadaSetUpAll);

  testWidgets(
      'S-11a · el PIN nuevo de Ajustes VERIFICA (y el erróneo no)',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() => _crearPinComoAjustes('2468'));
    final perfil = PerfilService.instance;
    final hash = await tester.runAsync(() => perfil.getPinHash());
    expect(hash, isNotNull);
    expect(hash!.startsWith('v2\$'), isTrue,
        reason: 'formato v2 (sal propia + vueltas), no el literal');
    expect(await tester.runAsync(() => perfil.verificarPin('2468')),
        isTrue,
        reason: 'el PIN recién creado entra: la regresión de la '
            '1.36 no vuelve');
    expect(await tester.runAsync(() => perfil.verificarPin('0000')),
        isFalse);
  });

  testWidgets(
      'S-11b · vuelta con la inactividad vencida: el bloqueo '
      'salta y el PIN correcto desbloquea; con actividad '
      'fresca abre libre y el `paused` sella la salida',
      (tester) async {
    final toques = ContadorToques();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await _crearPinComoAjustes('1234');
      // La última actividad fue hace 60 min (bloqueo: 15 min):
      // el teléfono estuvo fuera una hora y el usuario vuelve.
      await PerfilService.instance.setUltimaActividad(DateTime.now()
          .subtract(const Duration(minutes: 60))
          .millisecondsSinceEpoch);
    });

    // Al volver a abrir la app, el bloqueo SALTA.
    await jornadaMontarHome(tester);
    await jornadaEsperar(tester, find.byType(PinLockScreen));
    expect(find.byType(PinLockScreen), findsOneWidget,
        reason: 'G06-28: con la inactividad vencida, la vuelta '
            'empieza por el PIN, no por la principal');

    // PIN correcto por el teclado de la pantalla: desbloquea.
    for (final d in ['1', '2', '3', '4']) {
      await toques.tap(tester, find.text(d).last);
      await tester.pump(const Duration(milliseconds: 200));
    }
    await jornadaDrenar(tester, vueltas: 6);
    expect(find.byType(PinLockScreen), findsNothing,
        reason: 'con el PIN correcto, la principal vuelve');

    // El desbloqueo selló actividad fresca: el `paused` de
    // salida sella con la hora actual (137-01) — se verifica
    // el sello, que es la mitad que decide el próximo retorno.
    final antes = await tester.runAsync(
        () => PerfilService.instance.getUltimaActividad());
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await jornadaDrenar(tester, vueltas: 2);
    final trasInactive = await tester.runAsync(
        () => PerfilService.instance.getUltimaActividad());
    expect(trasInactive, antes,
        reason: 'el `inactive` de retorno NO renueva el sello '
            '(ese era G06-28)');
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await jornadaDrenar(tester, vueltas: 3);
    final trasPaused = await tester.runAsync(
        () => PerfilService.instance.getUltimaActividad());
    expect(trasPaused, isNotNull);
    expect(
        DateTime.now().millisecondsSinceEpoch - trasPaused!,
        lessThan(5 * 60 * 1000),
        reason: 'el `paused` selló la salida con la hora actual');
    // ignore: avoid_print
    print('S-11b toques: ${toques.n}');
    await jornadaCerrarCascara(tester);
  });

  testWidgets(
      'S-11c · «Olvidé mi PIN»: cierra la sesión y borra el PIN',
      (tester) async {
    final toques = ContadorToques();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() => _crearPinComoAjustes('1234'));
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: PinLockScreen()));
    await jornadaDrenar(tester, vueltas: 6);
    await jornadaEsperar(tester, find.text('Olvidé mi PIN'));

    await toques.tap(tester, find.text('Olvidé mi PIN'));
    await jornadaDrenar(tester, vueltas: 6);
    await jornadaEsperar(tester, find.text('Cerrar sesión'));
    expect(find.textContaining('necesitarás tu contraseña'),
        findsWidgets,
        reason: 'la salida es la contraseña de la cuenta, '
            'no un bypass');
    await toques.tap(tester, find.text('Cerrar sesión'));
    await jornadaDrenar(tester, vueltas: 10);

    final hash = await tester.runAsync(
        () => PerfilService.instance.getPinHash());
    expect(hash, isNull,
        reason: 'el PIN «olvidado» no sobrevive al cierre');
    expect(AuthService().session, isNull,
        reason: 'la sesión quedó cerrada: la vuelta pide la '
            'contraseña de la cuenta');
    // ignore: avoid_print
    print('S-11c toques: ${toques.n}');
    await jornadaCerrarCascara(tester);
  });
}
