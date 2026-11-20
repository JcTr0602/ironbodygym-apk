/// Yunque 1.37 · Corrección B-02 (MEDIA, fila 137-12):
/// el sello «EN COLA» del detalle de arqueo era una foto —
/// solo se recalculaba al cargar o al cambiar de moneda. Si
/// la sync confirma la liquidación con la pantalla abierta,
/// el sello y el panel «Deshacer» quedaban pintados sobre
/// una liquidación ya confirmada hasta un refresco manual.
///
/// Aquí: con la pantalla viva, la op pasa a «aplicada»
/// (confirmada) y la app vuelve a primer plano; el sello y
/// el panel deben caer SIN tocar nada, porque el panel de
/// una liquidación confirmada no se pinta (el rebote no es
/// solo al pulsar «Deshacer»).
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/arqueo.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'confirmada con la pantalla abierta: sello y panel caen al volver',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      final d = await LocalDb.instance.db;
      await d.insert('ops_queue', {
        'op_uuid': 'test-yunque-b02-liq',
        'tipo': 'liquidar_caja',
        'payload': jsonEncode({
          'entrenador_telegram_id': 969869611,
          'moneda': 'CUP',
          'monto': 900,
        }),
        'estado': 'pendiente',
        'creada_ts': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      });
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
        home: DetalleArqueoScreen(telegramId: 969869611, nombre: 'Duany')));
    await jornadaDrenar(tester, vueltas: 10);
    await jornadaEsperar(tester, find.text('EN COLA'));
    expect(find.text('EN COLA'), findsOneWidget);
    expect(find.textContaining('Liquidación en cola'), findsOneWidget);
    expect(find.text('Deshacer liquidación'), findsOneWidget);

    // La sync confirma la liquidación (la op sale de la cola
    // viva: pasa a «aplicada») con la pantalla abierta.
    await tester.runAsync(() async {
      final d = await LocalDb.instance.db;
      await d.update('ops_queue', {'estado': 'aplicada'},
          where: 'op_uuid = ?', whereArgs: ['test-yunque-b02-liq']);
    });
    // La app vuelve a primer plano (p. ej. Jc regresa de otra
    // app mientras el push confirmaba en segundo plano).
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await jornadaDrenar(tester, vueltas: 10);

    expect(find.text('EN COLA'), findsNothing,
        reason: 'el sello no puede sobrevivir a la confirmación');
    expect(find.textContaining('Liquidación en cola'), findsNothing,
        reason: 'el panel «Deshacer» no se pinta sobre una confirmada');
    expect(find.text('Deshacer liquidación'), findsNothing);
    expect(tester.takeException(), isNull);
    // La simulación de «volver» encendió el auto-refresco
    // de sesión de Supabase (temporizador periódico): se
    // apaga volviendo a pausa, como hace el sistema (misma
    // nota que en jornada1_bandeja_test).
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await jornadaDrenar(tester, vueltas: 4);
  });
}
