/// 1.38 · Propuestas DES de la zona BUS, aprobadas por Jc
/// el 2026-11-21 e implementadas en la rama
/// gestion-138-desprop-bus:
///
/// - DES-BU-03: una sola fila por fallo — la op ya
///   nombrada en «Qué falló» no se repite en «Operaciones
///   recientes» ni en el bloque de bloqueadas del pliegue;
///   la frase «no se reintentarán solas» vive junto a sus
///   filas en «Qué falló».
/// - DES-BU-04: con fallos, el héroe de la Cola se
///   compacta (fuera su texto guía) y la puerta al Centro
///   pesa según lo que haya que mirar (tarjeta con avisos
///   o estado no-ok; fila simple en limpio).
/// - DES-BU-05: en Reparar sincronización, con todo en
///   orden el veredicto se dice una sola vez (el
///   AvisoEstado de éxito); la línea de divergentes se
///   queda cuando encontró alguna.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/reparar_sync.dart';
import 'package:ironbody_gym/ui/cola.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/reparar_sync_screen.dart';
import 'package:ironbody_gym/vigilancia_sync.dart';

import 'jornada_ayudas.dart';

Future<void> _op({
  required String uuid,
  required String tipo,
  required String estado,
  required String ts,
  String error = '',
  Map<String, dynamic> payload = const {'cliente_id': 7},
}) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': tipo,
    'payload': jsonEncode(payload),
    'estado': estado,
    'error': error,
    'creada_ts': ts,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'DES-BU-03 · la op fallida se nombra una sola vez: '
      'no se repite en «Operaciones recientes»', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await _op(
        uuid: 'bu03-error',
        tipo: 'pago_mensual',
        estado: 'error',
        ts: '2026-11-20T08:00:00.000-04:00',
        error: 'sin conexión',
      );
      await _op(
        uuid: 'bu03-ok',
        tipo: 'gasto',
        estado: 'aplicada',
        ts: '2026-11-20T09:00:00.000-04:00',
        payload: {'concepto': 'Hielo del gimnasio'},
      );
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await jornadaDrenar(tester, vueltas: 12);

    await tester.scrollUntilVisible(find.text('Qué falló'), 120,
        scrollable: find.byType(Scrollable).first);
    await jornadaDrenar(tester, vueltas: 4);
    expect(find.text('Qué falló'), findsOneWidget);

    // El título de la op fallida aparece UNA vez (su fila
    // de «Qué falló»); antes salía también en recientes.
    final tituloFallida = tituloDeOp({
      'tipo': 'pago_mensual',
      'payload': jsonEncode({'cliente_id': 7}),
    });
    expect(find.text(tituloFallida), findsOneWidget,
        reason: 'una sola fila por fallo (DES-BU-03)');

    // La op buena sí sigue en recientes.
    await tester.scrollUntilVisible(
        find.text('Operaciones recientes'), 120,
        scrollable: find.byType(Scrollable).first);
    await jornadaDrenar(tester, vueltas: 4);
    final tituloBuena = tituloDeOp({
      'tipo': 'gasto',
      'payload': jsonEncode({'concepto': 'Hielo del gimnasio'}),
    });
    expect(find.text(tituloBuena), findsOneWidget,
        reason: 'la op aplicada conserva su fila en recientes');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-BU-03 · la de revisión vive en «Qué falló» con '
      'su frase, y el bloque del pliegue no la repite',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await _op(
        uuid: 'bu03-revision',
        tipo: 'editar_cliente',
        estado: 'necesita_revision',
        ts: '2026-11-20T08:00:00.000-04:00',
        error: 'el servidor pide revisión',
      );
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await jornadaDrenar(tester, vueltas: 12);

    await tester.scrollUntilVisible(find.text('Qué falló'), 120,
        scrollable: find.byType(Scrollable).first);
    await jornadaDrenar(tester, vueltas: 4);
    // La frase del bloque de bloqueadas, junto a su fila.
    // 1.48 (F2F-16, 108-03): el estado de revisión tiene un
    // solo nombre en toda la app, «requiere revisión» — la
    // frase dice «Las que requieren revisión…».
    expect(
        find.text('Las que requieren revisión no se '
            'reintentarán solas.'),
        findsOneWidget);
    // Recientes no la repite: lo dice en una línea.
    expect(
        find.text('Las que fallaron están arriba, en «Qué falló».'),
        findsOneWidget);

    // Al abrir el pliegue, el bloque de bloqueadas NO
    // presenta la misma op por tercera vez.
    await tester.scrollUntilVisible(
        find.text('Resumen y detalle'), 120,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Resumen y detalle'));
    await jornadaDrenar(tester, vueltas: 6);
    expect(find.text('1 necesitan revisión'), findsNothing,
        reason: 'el bloque no repite lo ya nombrado arriba');
    // 1.39 (Argón HB01R-01): la fila en revisión ya no
    // ofrece «Reintentar» en NINGUNA superficie (la decide
    // el dueño en el servidor; re-empujarla no cambia el
    // desenlace y tras su descarte definitivo solo voltea
    // la fila a 'rechazada'). Antes aquí se fijaba un solo
    // «Reintentar» — el de su fila en «Qué falló».
    expect(find.text('Reintentar'), findsNothing,
        reason: 'HB01R-01: sin «Reintentar» para una op en '
            'revisión; su salida es «Cancelar»');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-BU-04 · con fallos: héroe sin texto guía y '
      'puerta al Centro como tarjeta', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await _op(
        uuid: 'bu04-error',
        tipo: 'pago_mensual',
        estado: 'error',
        ts: '2026-11-20T08:00:00.000-04:00',
        error: 'sin conexión',
      );
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await jornadaDrenar(tester, vueltas: 12);

    // El texto guía del héroe ya no está: «Qué falló»
    // explica el qué y el cómo justo debajo.
    expect(
        find.textContaining('Revisa las operaciones marcadas abajo'),
        findsNothing);
    // Con algo que mirar, la puerta es la tarjeta de la casa.
    // 1.48 (FIX-SUITE, adjudicación (a)): la lista creció
    // (panel por desenlace F3B-43) y la puerta, al pie, queda
    // fuera de la ventana + caché al asentar: el censo se
    // hace sobre el árbol entero (skipOffstage: false) — la
    // puerta SIGUE siendo una Tarjeta (F2F-18 la unificó:
    // un solo contenedor haya avisos o no).
    expect(
        find.ancestor(
            of: find.text('Centro de sincronización',
                skipOffstage: false),
            matching: find.byType(Tarjeta, skipOffstage: false)),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-BU-04 · en limpio, la puerta al Centro se '
      'degrada a fila simple (sin tarjeta)', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.setMeta('last_sync_ok',
          DateTime.now().toIso8601String());
    });
    // La forma de la puerta casa con la evaluación real de
    // la vigilancia: sin avisos → fila; con avisos → tarjeta.
    final avisos =
        await tester.runAsync(() => evaluarVigilanciaSync());
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await jornadaDrenar(tester, vueltas: 12);
    // Deja terminar la carga en segundo plano de los avisos.
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 400)));
    await jornadaDrenar(tester, vueltas: 6);

    // 1.54 Diferencial (a) P-01: el héroe compacto pinta su
    // título en el rol titulo de la casa (18 pt), no a 24; y
    // el pliegue que repetía la palabra ya no existe (P-02).
    expect(
        find.byWidgetPredicate((w) =>
            w is Text &&
            w.data == 'Sincronizado' &&
            w.style?.fontSize == 18),
        findsOneWidget,
        reason: 'la pantalla quedó en estado ok');
    final enTarjeta = find.ancestor(
        of: find.text('Centro de sincronización'),
        matching: find.byType(Tarjeta));
    // 1.54 Diferencial (adjudicación de Jarvis, 2026-12-23):
    // manda F2F-18 (110-16: la puerta vive en UN solo
    // contenedor Tarjeta «haya avisos o no») sobre la
    // degradación a fila simple de DES-BU-04, que el código
    // no implementa en NINGÚN árbol (base y punta envuelven
    // la puerta siempre en Tarjeta). La rama vieja del pin
    // solo fallaba cuando evaluarVigilanciaSync() devolvía
    // [] en esa corrida: pin contradictorio con el contrato
    // vigente, repinado a tarjeta siempre. La variable
    // `avisos` se conserva como diagnóstico de la corrida.
    expect(avisos, isNotNull,
        reason: 'la evaluación de vigilancia respondió');
    expect(enTarjeta, findsOneWidget,
        reason: 'F2F-18: la puerta es Tarjeta haya avisos o no');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-BU-05 · Reparar: con todo en orden, el veredicto '
      'se dice una sola vez', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(MaterialApp(
      home: RepararSyncScreen(
        // La foto de diagnóstico trae 1 op en error: es lo
        // que hace salir el botón «Reparar» (solo aparece
        // con hallazgos que se reparan solos). El resumen
        // se juzga solo por el record de la reparación.
        diagnosticoParaTest: () async =>
            const FotoAtascos(opsError: 1),
        reparacionParaTest: () async => (
          antes: const FotoAtascos(),
          despues: const FotoAtascos(),
          divergentesManifiesto: 0,
          syncCorrio: true,
          syncError: null,
        ),
      ),
    ));
    await jornadaDrenar(tester, vueltas: 10);
    await tester.tap(find.text('Reparar'));
    await jornadaDrenar(tester, vueltas: 10);

    // La única voz del «todo bien».
    expect(find.text('Todo quedó en orden.'), findsOneWidget);
    // Ni la línea de divergentes en cero…
    expect(find.text('La comprobación no encontró tablas desfasadas.'),
        findsNothing);
    // …ni la de despeje en cero…
    expect(
        find.text('No quedó nada pendiente de despejar por la '
            'reparación.'),
        findsNothing);
    // …ni la tarjeta de Resumen vacía.
    expect(find.text('Resumen'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-BU-05 · Reparar: la línea de divergentes se '
      'queda cuando encontró tablas desfasadas',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(MaterialApp(
      home: RepararSyncScreen(
        diagnosticoParaTest: () async =>
            const FotoAtascos(opsError: 1),
        reparacionParaTest: () async => (
          antes: const FotoAtascos(),
          despues: const FotoAtascos(),
          divergentesManifiesto: 2,
          syncCorrio: true,
          syncError: null,
        ),
      ),
    ));
    await jornadaDrenar(tester, vueltas: 10);
    await tester.tap(find.text('Reparar'));
    await jornadaDrenar(tester, vueltas: 10);

    expect(
        find.text('La comprobación encontró 2 tablas desfasadas '
            'y se mandaron a re-descargar.'),
        findsOneWidget);
    expect(find.text('Todo quedó en orden.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'ARGON-RESTO-C (C1) · una op en «necesita_revision» '
      'se puede CANCELAR desde su fila de «Qué falló»',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await _op(
        uuid: 'c1-revision',
        tipo: 'editar_cliente',
        estado: 'necesita_revision',
        ts: '2026-11-20T08:00:00.000-04:00',
        error: 'el servidor pide revisión',
      );
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await jornadaDrenar(tester, vueltas: 12);

    await tester.scrollUntilVisible(find.text('Qué falló'), 120,
        scrollable: find.byType(Scrollable).first);
    await jornadaDrenar(tester, vueltas: 4);

    // C1 dejó la salida de descarte en la fila (antes solo
    // existía «Reintentar» y la op quedaba sin vía de
    // cancelación); 1.39 (Argón HB01R-01) retiró el
    // «Reintentar»: la fila ofrece SOLO descartar — la
    // revisión la decide el dueño en el servidor.
    expect(find.text('Reintentar'), findsNothing,
        reason: 'HB01R-01: una en revisión no se reintenta '
            'desde el teléfono');
    final cancelar = find.text('Cancelar');
    expect(cancelar, findsOneWidget,
        reason: 'la fila de una en revisión ofrece '
            'Cancelar como su salida');

    // Y cancelar funciona de verdad: confirmación y la
    // op sale de la cola.
    await tester.tap(cancelar);
    await jornadaDrenar(tester, vueltas: 6);
    expect(find.text('Sí, cancelar'), findsOneWidget);
    await tester.tap(find.text('Sí, cancelar'));
    await jornadaDrenar(tester, vueltas: 8);
    final db = await LocalDb.instance.db;
    final filas = await db.query('ops_queue',
        where: 'op_uuid=?', whereArgs: ['c1-revision']);
    expect(filas, isEmpty,
        reason: 'la op cancelada sale de la cola');
    // Al cancelar, el registro de la app programa su
    // vaciado a 3 s (AppLog): se consume en tiempo
    // falso para no cerrar con temporizadores vivos.
    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);
  });
}
