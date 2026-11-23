/// 1.39 · Re-auditoría de Argón a H-BANCO-01 (IBG-HB01R):
/// las correcciones de APP del veredicto APTO CON
/// CORRECCIONES.
///
/// - HB01R-01: el ciclo «Reintentar» → 'rechazada' →
///   «Reenviar» sobre un cobro descartado por el dueño.
///   (a) Dictamen de código: _reenviar NO genera un op_uuid
///   nuevo (es un UPDATE de la misma fila) — el riesgo ALTA
///   de insertar el pago descartado queda refutado en el
///   INFORME del carril; aquí se caza el daño MEDIA de UI:
///   explicacionOp gana la rama del descarte definitivo y
///   las filas en revisión pierden «Reintentar».
/// - HB01R-02: REFUTADO por composición — la secuencia del
///   veredicto exige que el espejo muestre el vencimiento
///   real aprobado (== el optimista, sin sello) con la op
///   aún cancelable, y ese estado no es alcanzable: al
///   entrar en revisión la reversión ya devolvió el espejo
///   al anterior; con la op viva ni el pull (fusión F-18)
///   ni el refresco puntual pisan el espejo; y el barrido
///   re-chequea las ops en revisión en cada ciclo, así que
///   la aprobación la cierra 'aplicada' (no cancelable)
///   antes de que la verdad aterrice. Los tests de la
///   familia C componen esa cadena con las funciones
///   reales y fijan las guardas.
/// - HB01-09 (app): los dos huecos de batería señalados —
///   el Caso 10 de la rama hbanco01-argon pasaba el motivo
///   a mano sin ejercitar motivoRechazo sobre el camino de
///   fallback (rec.error null), y el cierre 'aplicada' con
///   duplicado:true solo estaba probado en la rama 'ajeno'.
///   Aquí viven en archivo propio para no colisionar con
///   los Casos 9–12 que aquella rama añadió a
///   hbanco01_c2_test.dart.
///
/// Arnés: el de hbanco01_c2 (BD ffi vacía por test) y el
/// de aplica_137_cola (sesión de dueño con JWT falso) para
/// los dos casos de widget.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/errores_sync.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/ui/cola.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// El texto EXACTO con el que el servidor sella una op
/// descartada por el dueño (ironbody/sync.py,
/// apply_operations: el re-empuje de una op con incidencia
/// 'descartada' rebota con este motivo).
const _msgDescarteDueno =
    'operación descartada por el dueño: el descarte es '
    'definitivo y no se puede re-aplicar';

const _motivoC1 =
    'Cobro repetido el mismo día: ya hay un pago igual de este '
    'cliente hoy y no se cobró dos veces; lo está revisando el '
    'dueño';

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_hbanco01r.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

int _seq = 9200;

Future<void> _espejoCliente(
    Database db, int cid, String pagadoHasta) async {
  await db.insert('clientes', {
    'id': cid,
    'data': jsonEncode({
      'id': cid,
      'nombre': 'Cliente HB01R $cid',
      'pagado_hasta': pagadoHasta,
    }),
    'sync_seq': _seq++,
  });
}

/// Pinta el optimista como el preview de cobro: espejo +
/// sello de procedencia + op en la cola ya enviada.
Future<void> _pintarOptimista(
  Database db, {
  required String uuid,
  required int cid,
  required String optimista,
  String anterior = '2026-11-20',
}) async {
  await LocalDb.instance.updateMirrorPagadoHasta(cid, optimista);
  await LocalDb.instance.registrarProcedenciaPago(cid, uuid);
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'pago_mensual',
    'payload': jsonEncode({
      'cliente_id': cid,
      'monto': 2000,
      'metodo': 'efectivo',
      'periodo': 'mensual',
      'meses': 1,
      'fecha': '2026-11-21',
      'pagado_hasta': optimista,
      'pagado_hasta_anterior': anterior,
    }),
    'estado': 'enviada',
    'creada_ts': '2026-11-21T10:00:00-04:00',
  });
}

Future<Map<String, dynamic>> _filaCliente(int cid) async {
  final filas = await LocalDb.instance.mirrorPorIds('clientes', [cid]);
  return filas.single;
}

Future<String> _estadoOp(Database db, String uuid) async {
  final ops = await db.query('ops_queue',
      columns: ['estado'], where: 'op_uuid=?', whereArgs: [uuid]);
  return '${ops.single['estado']}';
}

/// Cierra la op como necesita_revision con el sobre de
/// (c1), por el barrido real (el mismo camino del Caso 1
/// de hbanco01_c2).
Future<void> _cerrarEnRevision(String uuid, int cid) async {
  await SyncEngine.instance.barridoConfirmacion(
    verificar: (uuids) async => {
      for (final u in uuids)
        u: (
          estado: 'necesita_revision',
          resultado: {
            'ok': false,
            'error': _motivoC1,
            'necesita_revision': true,
            'resultado': {
              'cliente_id': cid,
              'pagado_hasta': '2026-11-20',
              'monto': 2000.0,
              'duplicado': true,
            },
          },
          error: _motivoC1,
        ),
    },
  );
}

String _jwtFalso(String email, int telegramId) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000e6',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _sesionDueno(WidgetTester tester) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso('jc@ironbody.local', 735772141),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e6',
      'aud': 'authenticated',
      'email': 'jc@ironbody.local',
      'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await tester.runAsync(() async {
    await Supabase.instance.client.auth.setInitialSession(sesion);
  });
}

Future<void> _pumps(WidgetTester tester, [int n = 16]) async {
  for (var i = 0; i < n; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 80));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_hbanco01r.db';

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    const dirFuentes =
        '/home/hatch/flutter-sdk/flutter/bin/cache/artifacts/material_fonts';
    final loader = FontLoader('Roboto');
    for (final f in [
      'Roboto-Regular.ttf',
      'Roboto-Medium.ttf',
      'Roboto-Bold.ttf'
    ]) {
      final bytes = await File('$dirFuentes/$f').readAsBytes();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('hb01r_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (_, __) {}));
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await _bdVacia();
  });

  group('HB01R-01 · explicacionOp ante el descarte '
      'definitivo del dueño', () {
    test('rechazada con el texto del servidor: rama '
        'dedicada, sin empujar a reintentar', () {
      final e = explicacionOp(
          estado: 'rechazada', error: _msgDescarteDueno);
      expect(e.motivo, contains('descartó esta operación'));
      expect(e.motivo, contains('descarte es definitivo'));
      expect(e.accion, 'No es necesario reintentar: descártala.');
    });

    test('necesita_revision con el texto del servidor: la '
        'misma rama (la fila volteada tras el descarte)',
        () {
      final e = explicacionOp(
          estado: 'necesita_revision', error: _msgDescarteDueno);
      expect(e.accion, 'No es necesario reintentar: descártala.');
    });

    test('el predicado reconoce el texto del servidor y '
        'no confunde otros motivos', () {
      expect(esDescarteDefinitivoDueno(_msgDescarteDueno), isTrue);
      expect(
          esDescarteDefinitivoDueno(
              'el descarte es definitivo'),
          isTrue);
      expect(esDescarteDefinitivoDueno(_motivoC1), isFalse);
      expect(esDescarteDefinitivoDueno(''), isFalse);
      expect(
          esDescarteDefinitivoDueno('El cliente ya no existe '
              'en el servidor (fue eliminado).'),
          isFalse);
    });

    test('guarda: el motivo de (c1) conserva su traducción '
        'dedicada (la rama nueva no la sombrea)', () {
      final e = explicacionOp(
          estado: 'necesita_revision', error: _motivoC1);
      expect(e.motivo,
          'Cobro repetido el mismo día: lo está revisando el dueño.');
      expect(e.accion, contains('La decide el dueño'));
    });
  });

  group('HB01-09 (app) · los dos huecos de batería', () {
    test('Caso 10 corregido: el motivo sale de '
        'motivoRechazo(rec.resultado, rec.error) sobre el '
        'camino de fallback, con rec.error en null', () {
      // La fila del GET de fallback: sin columna `estado`
      // ni columna `error` — el motivo vive SOLO dentro
      // del sobre. El Caso 10 de la rama hbanco01-argon
      // pasaba error: _motivoC1 a mano a explicacionOp y
      // nunca ejercitaba esta extracción.
      final fila = <String, dynamic>{
        'op_uuid': 'hb01r-fallback',
        'aplicada': true,
        'resultado': {
          'ok': false,
          'error': _motivoC1,
          'necesita_revision': true,
          'resultado': {
            'cliente_id': 601,
            'pagado_hasta': '2026-11-20',
            'monto': 2000.0,
            'duplicado': true,
          },
        },
      };
      final rec = normalizarFilaResultado(fila);
      expect(rec.error, isNull,
          reason: 'la premisa del hueco: el fallback no '
              'trae columna de error');
      final motivo = motivoRechazo(rec.resultado, rec.error);
      expect(motivo, _motivoC1,
          reason: 'el motivo se extrae del sobre, no de '
              'una columna que el fallback no trae');
      final e = explicacionOp(
          estado: 'necesita_revision', error: motivo ?? '');
      expect(e.motivo,
          'Cobro repetido el mismo día: lo está revisando el dueño.');
      expect(e.accion, contains('La decide el dueño'));
    });

    test('cierre aplicada con duplicado:true sobre el '
        'optimista PROPIO: reconcilia al autoritativo y '
        'limpia el sello', () async {
      final db = await LocalDb.instance.db;
      const cid = 602;
      const uuid = 'hb01r-aplicada-duplicado-propio';
      await _espejoCliente(db, cid, '2026-11-20');
      await _pintarOptimista(db,
          uuid: uuid, cid: cid, optimista: '2026-12-20');

      // El desenlace del Caso I del servidor: el dueño
      // aprobó una op que ya estaba en applied_ops — el
      // cierre es 'aplicada' con duplicado:true y el
      // resultado previo (sin escritura nueva).
      await SyncEngine.instance.barridoConfirmacion(
        verificar: (uuids) async => {
          for (final u in uuids)
            u: (
              estado: 'aplicada',
              resultado: {
                'ok': true,
                'resultado': {
                  'cliente_id': cid,
                  'pagado_hasta': '2026-11-20',
                  'monto': 2000.0,
                  'duplicado': true,
                },
              },
              error: null,
            ),
        },
      );

      expect(await _estadoOp(db, uuid), 'aplicada');
      final fila = await _filaCliente(cid);
      expect(fila['pagado_hasta'], '2026-11-20',
          reason: 'sin escritura: el optimista propio se '
              'reconcilia al autoritativo del resultado');
      expect(fila['ultimo_pago_op_uuid'], isNull,
          reason: 'el sello de una op sin escritura no '
              'sobrevive (H5)');
    });
  });

  group('HB01R-02 · la secuencia del veredicto, compuesta '
      'con las funciones reales (refutación)', () {
    test('con la op en revisión, la verdad del servidor '
        'no aterriza en el espejo y Cancelar no revierte '
        'ningún valor real', () async {
      final db = await LocalDb.instance.db;
      const cid = 603;
      const uuid = 'hb01r-r02-secuencia';
      await _espejoCliente(db, cid, '2026-11-20');
      await _pintarOptimista(db,
          uuid: uuid, cid: cid, optimista: '2026-12-20');

      // Paso 2 del veredicto: la op cae en revisión → la
      // reversión de la rama ya devolvió el espejo al
      // anterior y limpió el sello.
      await _cerrarEnRevision(uuid, cid);
      expect(await _estadoOp(db, uuid), 'necesita_revision');
      var fila = await _filaCliente(cid);
      expect(fila['pagado_hasta'], '2026-11-20');
      expect(fila['ultimo_pago_op_uuid'], isNull);

      // Paso 3 del veredicto, intentado por la vía real:
      // el dueño aprueba en el servidor y su verdad
      // (2026-12-20) intentaría aterrizar por el refresco
      // puntual — con la op viva, el refresco se niega
      // (su guarda interna) y el espejo no se mueve. El
      // pull hace lo mismo por la fusión F-18.
      final verdadServidor = jsonEncode({
        'id': cid,
        'nombre': 'Cliente HB01R $cid',
        'pagado_hasta': '2026-12-20',
      });
      expect(
          await LocalDb.instance
              .refrescarMirrorCliente(cid, verdadServidor, 9999),
          isFalse,
          reason: 'con una op no terminal viva para el '
              'cliente, el refresco no pisa el espejo');
      fila = await _filaCliente(cid);
      expect(fila['pagado_hasta'], '2026-11-20',
          reason: 'el estado peligroso del veredicto '
              '(espejo == valor real == optimista, sin '
              'sello, op cancelable) no se produce');

      // Paso 4 del veredicto: el entrenador pulsa
      // «Cancelar» — la reversión del embudo casa por
      // valor, pero el espejo ya muestra el ANTERIOR (no
      // el optimista): no hay nada que destruir.
      expect(await LocalDb.instance.cancelOp(uuid), isTrue);
      fila = await _filaCliente(cid);
      expect(fila['pagado_hasta'], '2026-11-20',
          reason: 'Cancelar no revirtió ningún valor '
              'real: el espejo quedó como la reversión de '
              'la revisión lo dejó');

      // Y muerta la op, la verdad del servidor aterriza
      // por la misma vía que antes se negó.
      expect(
          await LocalDb.instance
              .refrescarMirrorCliente(cid, verdadServidor, 10000),
          isTrue);
      fila = await _filaCliente(cid);
      expect(fila['pagado_hasta'], '2026-12-20');
    });

    test('el barrido re-chequea la op en revisión: la '
        'aprobación del dueño la cierra aplicada y deja '
        'de ser cancelable', () async {
      final db = await LocalDb.instance.db;
      const cid = 604;
      const uuid = 'hb01r-r02-barrido';
      await _espejoCliente(db, cid, '2026-11-20');
      await _pintarOptimista(db,
          uuid: uuid, cid: cid, optimista: '2026-12-20');
      await _cerrarEnRevision(uuid, cid);
      expect(await _estadoOp(db, uuid), 'necesita_revision');

      // El dueño aprueba: en el siguiente ciclo el
      // barrido (que itera TODAS las no terminales, no
      // solo las 'enviada') la confirma 'aplicada'.
      await SyncEngine.instance.barridoConfirmacion(
        verificar: (uuids) async => {
          for (final u in uuids)
            u: (
              estado: 'aplicada',
              resultado: {
                'ok': true,
                'resultado': {
                  'cliente_id': cid,
                  'pagado_hasta': '2026-12-20',
                  'monto': 2000.0,
                },
              },
              error: null,
            ),
        },
      );
      expect(await _estadoOp(db, uuid), 'aplicada');
      expect(await LocalDb.instance.cancelOp(uuid), isFalse,
          reason: 'una op terminal no es cancelable: la '
              'ventana del paso 4 del veredicto se cierra '
              'en el primer ciclo tras la aprobación');
    });
  });

  group('HB01R-01 · la cola sin «Reintentar» en revisión',
      () {
    Future<void> _opCola({
      required String uuid,
      required String estado,
      required String error,
    }) async {
      final db = await LocalDb.instance.db;
      await db.insert('ops_queue', {
        'op_uuid': uuid,
        'tipo': 'pago_mensual',
        'payload': jsonEncode({'cliente_id': 7}),
        'estado': estado,
        'error': error,
        'creada_ts': '2026-11-21T08:00:00.000-04:00',
      });
    }

    testWidgets('una op en revisión ofrece «Cancelar» y '
        'ningún «Reintentar» en «Qué falló»', (tester) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await _opCola(
            uuid: 'r01-revision',
            estado: 'necesita_revision',
            error: _motivoC1);
      });
      await _sesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await _pumps(tester);

      await tester.scrollUntilVisible(find.text('Qué falló'), 120,
          scrollable: find.byType(Scrollable).first);
      await _pumps(tester, 4);
      expect(find.textContaining('Cobro repetido el mismo día'),
          findsWidgets,
          reason: 'la fila enseña su motivo dedicado');
      expect(find.text('Cancelar'), findsWidgets,
          reason: 'la salida de descarte sigue en la fila');
      expect(find.text('Reintentar'), findsNothing,
          reason: 'HB01R-01: la revisión la decide el '
              'dueño; no hay reintento que ofrecer');
      expect(find.byTooltip('Reintentar'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('una rechazada por descarte definitivo '
        'enseña la explicación nueva y su detalle no '
        'ofrece «Reenviar»', (tester) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await _opCola(
            uuid: 'r01-descarte',
            estado: 'rechazada',
            error: _msgDescarteDueno);
      });
      await _sesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await _pumps(tester);

      await tester.scrollUntilVisible(find.text('Qué falló'), 120,
          scrollable: find.byType(Scrollable).first);
      await _pumps(tester, 4);
      expect(find.textContaining('el descarte es definitivo'),
          findsWidgets,
          reason: 'la fila dice el desenlace en llano');
      expect(
          find.textContaining('No es necesario reintentar: '
              'descártala.'),
          findsWidgets);

      // El detalle: sin «Reenviar» (sería re-empujar el
      // mismo uuid contra el rebote seguro del servidor);
      // quedan «Reconocer rechazo» y «Cerrar».
      await tester.tap(
          find.textContaining('el descarte es definitivo').first);
      await _pumps(tester, 6);
      expect(find.text('Reenviar'), findsNothing,
          reason: 'HB01R-01: el detalle no destapa el '
              'reenvío de una op descartada por el dueño');
      expect(find.text('Reconocer rechazo'), findsOneWidget);
      expect(find.text('Cerrar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
