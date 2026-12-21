/// 1.53 (H-08, auditoría de la sección de sync) — el
/// callejón post-D7: el texto honesto de una op en
/// `necesita_revision` SIN `resultado_servidor` manda
/// «reintentarla desde esta cola», pero ninguna superficie
/// ofrecía ese botón (al dueño solo «Revisar», que abre
/// Incidencias — donde esa op no existe porque nunca llegó
/// al servidor — y «Cancelar»; al entrenador, solo
/// «Cancelar»). La cura es de cableado: «Reintentar»
/// aparece cuando `sinVeredictoServidor` en la fila de
/// «Qué falló», en la de recientes y en el detalle; las
/// ops CON veredicto no cambian (HB01R-01: se deciden en
/// Incidencias). Este test fija las dos caras en la fila.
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
    'sub': '00000000-0000-0000-0000-0000000000e9',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _sesion(WidgetTester tester,
    {required String email,
    required int telegramId,
    Map<String, dynamic> userMetadata = const {}}) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso(email, telegramId),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e9',
      'aud': 'authenticated',
      'email': email,
      'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
      'user_metadata': userMetadata,
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await tester.runAsync(() async {
    await Supabase.instance.client.auth.setInitialSession(sesion);
  });
}

Future<void> _sesionDueno(WidgetTester tester) =>
    _sesion(tester, email: 'jc@ironbody.local', telegramId: 735772141);

Future<void> _sesionEntrenador(WidgetTester tester) => _sesion(tester,
    email: 'duany@ironbody.local',
    telegramId: 999,
    userMetadata: {'nombre': 'Duany'});

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_curas153_h08.db$suf')).delete();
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

Future<void> _opRevision({
  required String uuid,
  required int telegramId,
  String? resultadoServidor,
}) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'pago_mensual',
    'payload': jsonEncode({'cliente_id': 7}),
    'estado': 'necesita_revision',
    'creada_ts': '2026-12-21T08:00:00.000-04:00',
    'telegram_id': telegramId,
    if (resultadoServidor != null)
      'resultado_servidor': resultadoServidor,
  });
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
    LocalDb.nombreArchivoDbForzado = 'test_curas153_h08.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('h08_docs');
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

  testWidgets(
      'H-08 dueño · revisión SIN veredicto: la fila ofrece '
      '«Reintentar» y no «Revisar»', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sesionDueno(tester);
    await tester.runAsync(() async {
      await _opRevision(uuid: 'rev-sin-veredicto', telegramId: 735772141);
    });
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);
    expect(find.text('Reintentar', skipOffstage: false), findsWidgets,
        reason: 'el texto de D7 promete reintentar desde la cola: '
            'el botón tiene que existir');
    expect(find.text('Revisar', skipOffstage: false), findsNothing,
        reason: 'sin veredicto no hay incidencia que revisar');
  });

  testWidgets(
      'H-08 dueño · revisión CON veredicto: la fila sigue en '
      '«Revisar» y no ofrece «Reintentar» (HB01R-01)',
      (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sesionDueno(tester);
    await tester.runAsync(() async {
      await _opRevision(
          uuid: 'rev-con-veredicto',
          telegramId: 735772141,
          resultadoServidor:
              jsonEncode({'estado': 'revision', 'motivo': 'revisar'}));
    });
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);
    expect(find.text('Revisar', skipOffstage: false), findsWidgets);
    expect(find.text('Reintentar', skipOffstage: false), findsNothing,
        reason: 'con veredicto, re-empujar no cambia el '
            'desenlace: se decide en Incidencias');
  });

  testWidgets(
      'H-08 entrenador · revisión SIN veredicto propia: la '
      'fila ofrece «Reintentar»', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sesionEntrenador(tester);
    await tester.runAsync(() async {
      await _opRevision(uuid: 'rev-entrenador', telegramId: 999);
    });
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);
    expect(find.text('Reintentar', skipOffstage: false), findsWidgets,
        reason: 'al entrenador el texto le promete reintentar '
            'desde esta cola');
  });
}
