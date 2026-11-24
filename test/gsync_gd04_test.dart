/// Test 1.39 (Argón GSYNC-PANTALLA GD-04) — la op en
/// revisión tiene puente a su resolución desde la Cola.
///
/// La fila de 'necesita_revision' solo ofrecía «Cancelar»
/// y el detalle lo mismo, mientras su propia explicación
/// manda al dueño a aprobar o descartar la incidencia —
/// una pantalla que solo se alcanzaba desde
/// Administración, sin indicación de dónde estaba. La
/// corrección añade «Revisar» (primario, solo dueño) en
/// la fila y en el detalle, navegando a
/// IncidenciasSyncScreen y recargando la Cola al volver;
/// «Cancelar» queda como salida secundaria. El
/// entrenador no resuelve incidencias: su fila no cambia.
///
/// Arnés: el de async05 (sesión falsa por
/// setInitialSession, BD ffi propia).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/cola.dart';
import 'package:ironbody_gym/ui/incidencias_sync.dart';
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

Future<void> _sesion(WidgetTester tester, String email, int tg) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso(email, tg),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e6',
      'aud': 'authenticated',
      'email': email,
      'app_metadata': {'telegram_id': tg, 'provider': 'email'},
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
      await File(p.join(dir, 'test_gd04.db$suf')).delete();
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

Future<void> _sembrarOpRevision({int? telegramId}) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': 'op-gd04-rev',
    'tipo': 'pago_mensual',
    'payload': jsonEncode({'cliente_id': 7, 'monto': 2000}),
    'estado': 'necesita_revision',
    'error': 'El servidor pidió revisión manual de esta operación.',
    'creada_ts': '2026-11-20T09:38:00.000-04:00',
    // Fusión 1.39 (costura con Hydrogen H1-05): la siembra
    // del entrenador estampa SU telegram_id — con la
    // autoría fallando CERRADO, una op sin firma no es
    // suya y ni siquiera la ve; la fila que GD-04 juzga
    // es la de SU op en revisión.
    if (telegramId != null) 'telegram_id': telegramId,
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
    LocalDb.nombreArchivoDbForzado = 'test_gd04.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('gd04_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (_, __) {}));
  });

  tearDownAll(() {
    LocalDb.nombreArchivoDbForzado = null;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await _bdVacia();
  });

  testWidgets(
      'GD-04 (dueño): la fila en revisión ofrece «Revisar» '
      'y el toque abre la pantalla de incidencias',
      (tester) async {
    await _sesion(tester, 'jc@ironbody.local', 735772141);
    await _sembrarOpRevision();
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);
    await tester.scrollUntilVisible(find.text('Qué falló'), 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);

    expect(find.text('Revisar'), findsOneWidget,
        reason: 'la salida primaria de la op en revisión '
            'es resolver su incidencia');
    expect(find.text('Cancelar'), findsWidgets,
        reason: 'el descarte local queda como secundario');

    await tester.tap(find.text('Revisar'));
    await _pumps(tester, 6);
    expect(find.byType(IncidenciasSyncScreen), findsOneWidget,
        reason: 'el puente llega a la pantalla donde se '
            'aprueba o descarta');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });

  testWidgets(
      'GD-04 (entrenador): la fila en revisión NO ofrece '
      '«Revisar» (no resuelve incidencias)', (tester) async {
    await _sesion(tester, 'duany@ironbody.local', 969869611);
    await _sembrarOpRevision(telegramId: 969869611);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);
    await tester.scrollUntilVisible(find.text('Qué falló'), 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);

    expect(find.text('Revisar'), findsNothing);
    expect(find.text('Cancelar'), findsWidgets,
        reason: 'su única salida sigue siendo el descarte '
            'local de siempre');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });
}
