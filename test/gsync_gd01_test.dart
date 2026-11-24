/// Test 1.39 (Argón GSYNC-PANTALLA GD-01) — la tarjeta en
/// vivo del Centro ya no pinta el check VERDE con trabajo
/// por subir.
///
/// El icono solo tenía cuatro ramas (corriendo, error,
/// sin verificar y el resto → check verde): con 2 ops en
/// la cola, el texto decía «Faltan 2 por subir» y el
/// icono era el check de «al día». La rama ámbar nueva
/// (espera / sin conexión / descarga, en AppColores.alerta)
/// cubre pendientes, sin línea y novedades por bajar; el
/// verde queda solo para el reposo verificado.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/ui/centro_sync.dart';
import 'package:ironbody_gym/ui/diseno.dart';

import 'jornada_ayudas.dart';

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'GD-01: con pendientes, el icono de la tarjeta en '
      'vivo es la espera ÁMBAR, no el check verde',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    for (final (uuid, tipo) in [
      ('gd01-uuid-1', 'pago_mensual'),
      ('gd01-uuid-2', 'gasto'),
    ]) {
      await LocalDb.instance
          .queueOp(opUuid: uuid, tipo: tipo, payload: const {});
    }
    SyncStatus? foto;
    await tester.runAsync(() async {
      foto = await SyncEngine.instance
          .fotoEstado()
          .timeout(const Duration(seconds: 30),
              onTimeout: () => SyncEngine.instance.currentStatus);
    });
    expect(foto!.pending, 2);

    jornadaViewport(tester);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const CentroSyncScreen(),
    ));
    await jornadaEsperar(tester, find.text('Faltan 2 por subir'),
        intentos: 90);
    expect(find.text('Faltan 2 por subir'), findsOneWidget);

    final filaVeredicto = find
        .ancestor(
          of: find.text('Faltan 2 por subir'),
          matching: find.byType(Row),
        )
        .first;
    final icono = tester.widget<Icon>(find
        .descendant(of: filaVeredicto, matching: find.byType(Icon))
        .first);
    expect(icono.icon, Icons.schedule_rounded,
        reason: 'pendientes = espera, no «al día»');
    expect(icono.icon, isNot(Icons.check_circle_rounded));
    expect(icono.color, AppColores.alerta,
        reason: 'ámbar de atención, no el verde de éxito');
    await jornadaCerrarCascara(tester);
  });
}
