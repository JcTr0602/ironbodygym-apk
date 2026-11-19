/// 1.37 (ASYNC-05, SYNC-05c/e adjudicado) — toda fila de
/// «Qué falló» tiene una salida que funciona:
/// - la rechazada SIN motivo no ofrece el «Reconocer»
///   roto (marcarOpRechazadaReconocida devuelve false sin
///   motivo): ofrece «Cancelar», que sí funciona;
/// - la rechazada CON motivo sigue ofreciendo «Reconocer»;
/// - la foto de incidencia no recuperable (sin archivo)
///   ofrece descarte con confirmación, y descartarla la
///   saca de la cuenta para siempre.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/cola.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_async05.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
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
    LocalDb.nombreArchivoDbForzado = 'test_async05.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('async05_docs');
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

  group('rechazadaSinMotivo (pura)', () {
    test('rechazada sin error ni resultado: sin motivo', () {
      expect(
          rechazadaSinMotivo(
              {'estado': 'rechazada', 'error': '', 'resultado_servidor': null}),
          isTrue);
    });

    test('rechazada con motivo en la columna error: con motivo', () {
      expect(
          rechazadaSinMotivo(
              {'estado': 'rechazada', 'error': 'motivo del servidor'}),
          isFalse);
    });

    test('rechazada con motivo en resultado_servidor: con motivo', () {
      expect(
          rechazadaSinMotivo({
            'estado': 'rechazada',
            'error': '',
            'resultado_servidor': jsonEncode({'error': 'motivo json'}),
          }),
          isFalse);
    });

    test('otro estado sin motivo no es una rechazada sin motivo', () {
      expect(rechazadaSinMotivo({'estado': 'error', 'error': ''}),
          isFalse);
    });
  });

  test('descartarFotoIncidenciaError borra solo la fila en error',
      () async {
    final db = await LocalDb.instance.db;
    await db.insert('incidencias_local', {
      'id': 'inc-padre',
      'tipo': 'sync',
      'descripcion': 'Padre',
      'estado': 'pendiente',
      'creada_por': 'Jc',
      'creada_en': '2026-11-18T09:00:00.000-04:00',
      'sync_estado': 'synced',
    });
    await db.insert('incidencias_fotos', {
      'id': 'foto-error',
      'incidencia_id': 'inc-padre',
      'local_path': '/no/existe/foto.jpg',
      'sync_estado': 'error',
      'creado_en': '2026-11-18T09:01:00.000-04:00',
    });
    await db.insert('incidencias_fotos', {
      'id': 'foto-retry',
      'incidencia_id': 'inc-padre',
      'local_path': '/no/existe/otra.jpg',
      'sync_estado': 'retry',
      'creado_en': '2026-11-18T09:02:00.000-04:00',
    });
    expect(await LocalDb.instance.descartarFotoIncidenciaError('foto-error'),
        isTrue);
    expect(await LocalDb.instance.fotosIncidenciasEnError(), isEmpty);
    // La de 'retry' no se toca ni con su id: la guarda de
    // estado protege el descarte.
    expect(
        await LocalDb.instance.descartarFotoIncidenciaError('foto-retry'),
        isFalse);
    final quedan = await db.query('incidencias_fotos');
    expect(quedan.map((f) => '${f['id']}').toList(), ['foto-retry']);
  });

  testWidgets(
      'la rechazada sin motivo ofrece «Cancelar» y no el '
      '«Reconocer» roto; la foto sin archivo ofrece descarte',
      (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      final db = await LocalDb.instance.db;
      await db.insert('ops_queue', {
        'op_uuid': 'op-rechazada-sin-motivo',
        'tipo': 'pago_mensual',
        'payload': jsonEncode({'cliente_id': 7}),
        'estado': 'rechazada',
        'error': '',
        'creada_ts': '2026-11-18T08:00:00.000-04:00',
      });
      await db.insert('incidencias_local', {
        'id': 'inc-padre-w',
        'tipo': 'sync',
        'descripcion': 'Padre widget',
        'estado': 'pendiente',
        'creada_por': 'Jc',
        'creada_en': '2026-11-18T09:00:00.000-04:00',
        'sync_estado': 'synced',
      });
      await db.insert('incidencias_fotos', {
        'id': 'foto-perdida-w',
        'incidencia_id': 'inc-padre-w',
        'local_path': '/no/existe/foto-perdida.jpg',
        'sync_estado': 'error',
        'creado_en': '2026-11-18T09:01:00.000-04:00',
      });
    });
    await _sesionDueno(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);

    await tester.scrollUntilVisible(find.text('Qué falló'), 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);

    // Dentro de la sección (por encima de «Operaciones
    // recientes»): la fila de la rechazada trae Cancelar.
    final seccionTop = tester.getTopLeft(find.text('Qué falló')).dy;
    final recientesTop =
        tester.getTopLeft(find.text('Operaciones recientes')).dy;
    expect(seccionTop, lessThan(recientesTop));
    expect(find.text('Cancelar'), findsWidgets,
        reason: 'la rechazada sin motivo tiene la salida '
            'que funciona');
    expect(find.text('Reconocer'), findsNothing,
        reason: 'sin motivo, «Reconocer» no se ofrece: '
            'siempre devolvía false');
    expect(find.byTooltip('Descartar'), findsOneWidget,
        reason: 'la foto no recuperable ofrece descarte');

    // El descarte pide confirmación y, confirmado, la fila
    // sale de la cuenta.
    await tester.tap(find.byTooltip('Descartar'));
    await _pumps(tester, 6);
    expect(find.text('Descartar foto de incidencia'), findsOneWidget);
    await tester.tap(find.text('Sí, descartar'));
    await _pumps(tester);
    final fotos = await tester.runAsync(
        () => LocalDb.instance.fotosIncidenciasEnError());
    expect(fotos, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });
}
