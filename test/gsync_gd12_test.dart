/// Test 1.39 (Argón GSYNC-PANTALLA GD-12, pata Home) — el
/// aviso de fallo de Home se siembra en frío desde el
/// error persistido.
///
/// _falloSync solo se encendía desde el listener en vivo
/// ante SyncPhase.error: un arranque en frío con el fallo
/// ya persistido (meta last_sync_error) no avisaba en
/// Home mientras la Cola estaba en rojo. La corrección
/// siembra desde la propia rama idle del listener: toda
/// foto que aún trae el error persistido (avisoSyncCorto)
/// enciende el banner — la re-emisión tras la carga
/// inicial es la siembra en frío — y el banner solo se
/// apaga cuando la foto ya no trae error vigente. El
/// descarte manual se recuerda por el sello del aviso.
///
/// Par de widget: con el error persistido, el banner de
/// Home dice «La bajada falló»; sin él, no aparece.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/componentes.dart';

import 'jornada_ayudas.dart';

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'GD-12: con el fallo persistido, Home abre con su '
      'banner de fallo encendido', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      // 1.41 (pieza 3): la siembra es un fallo de verdad
      // (sin_conexion) — bajada_incompleta pasó a ser un
      // corte parcial autorrecuperable y su aviso corto ya
      // no dice «La bajada falló» sino «Bajada parcial».
      await LocalDb.instance
          .setMeta('last_sync_error', 'sin_conexion');
      await LocalDb.instance
          .setMeta('last_sync_error_pierna', 'bajada');
    });

    await jornadaMontarHome(tester);
    await jornadaEsperar(tester, find.text('La bajada falló'),
        intentos: 60);

    expect(find.text('La bajada falló'), findsWidgets,
        reason: 'el banner nace del error persistido, sin '
            'esperar a que un ciclo nuevo falle en vivo');
    // 1.41 (pieza 2, veredicto de campo de Jc): el aviso
    // de sync del Mostrador ya no es una TARJETA enorme —
    // es la TIRA fina de una línea (icono, texto y
    // cierre). El contrato se mueve con él: el texto y
    // su icono viven, y NO viven dentro de una Tarjeta.
    expect(find.byIcon(Icons.sync_problem_rounded),
        findsWidgets);
    expect(
        find.descendant(
            of: find.byType(Tarjeta),
            matching: find.text('La bajada falló')),
        findsNothing,
        reason: 'la tira fina sustituyó a la tarjeta del '
            'banner (pieza 2 de la 1.41)');
    await jornadaCerrarCascara(tester);
  });

  testWidgets(
      'GD-12 (control): sin error persistido, Home no '
      'inventa el banner', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);

    await jornadaMontarHome(tester);
    await jornadaDrenar(tester, vueltas: 10);

    expect(find.text('La bajada falló'), findsNothing);
    expect(
        find.descendant(
            of: find.byType(Tarjeta),
            matching: find.byIcon(Icons.sync_problem_rounded)),
        findsNothing);
    await jornadaCerrarCascara(tester);
  });
}
