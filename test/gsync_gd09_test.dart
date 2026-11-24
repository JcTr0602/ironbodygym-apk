/// Test 1.39 (Argón GSYNC-PANTALLA GD-09, pata
/// principal) — ningún error crudo llega a la UI.
///
/// Tres superficies pintaban el error tal cual venía:
/// el subtítulo de la incidencia local fallida (el
/// sync_error crudo), el diálogo de aprobar incidencia
/// (el error crudo, cuando la fila de la misma pantalla
/// ya lo decía traducido) y el título del bloque de
/// bloqueadas (el tipo crudo; esa superficie solo se
/// pinta en el caso borde de una bloqueada ausente de
/// «Qué falló», sin cazador de widget: su corrección se
/// verifica por inspección). Las dos primeras pasan por
/// errorSyncLegible, cuyo fallback nunca devuelve texto
/// técnico.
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
      await File(p.join(dir, 'test_gd09.db$suf')).delete();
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

Future<void> _sembrarOpRevision() async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': 'op-gd09-rev',
    'tipo': 'pago_mensual',
    'payload': jsonEncode({'cliente_id': 7, 'monto': 2000}),
    'estado': 'necesita_revision',
    'error': 'El servidor pidió revisión manual de esta operación.',
    'creada_ts': '2026-11-20T09:38:00.000-04:00',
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
    LocalDb.nombreArchivoDbForzado = 'test_gd09.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('gd09_docs');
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
      'GD-09: la incidencia local fallida dice su error '
      'traducido, nunca el crudo', (tester) async {
    await _sesion(tester, 'jc@ironbody.local', 735772141);
    final db = await LocalDb.instance.db;
    await db.insert('incidencias_local', {
      'id': 'inc-local-gd09',
      'descripcion': 'Luces del pasillo fundidas',
      'sync_estado': 'error',
      'sync_error':
          'ClientException: Connection closed before full header was received',
      'creada_en': '2026-11-20T09:00:00.000-04:00',
    });
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);

    final fila = find.textContaining('Luces del pasillo fundidas');
    await tester.scrollUntilVisible(fila, 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);
    expect(fila, findsOneWidget);
    expect(find.textContaining('Error de conexión'), findsOneWidget,
        reason: 'el subtítulo dice el error traducido '
            '(errorSyncLegible)');
    expect(find.textContaining('ClientException'), findsNothing,
        reason: 'el sync_error crudo no llega a la UI');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });

  testWidgets(
      'GD-09: el diálogo de aprobar incidencia dice el '
      'error traducido, nunca el crudo', (tester) async {
    await _sesion(tester, 'jc@ironbody.local', 735772141);
    final db = await LocalDb.instance.db;
    await db.insert('incidencias_sync', {
      'id': 'inc-gd09',
      'data': jsonEncode({
        'id': 'inc-gd09',
        'tipo': 'pago_mensual',
        'estado': 'pendiente',
        'error':
            'PostgrestException(message: duplicate key value, code: 23505)',
        'creada_en': '2026-11-20T09:00:00.000-04:00',
        'dispositivo': 'Teléfono de prueba',
        'payload': '{}',
      }),
      'sync_seq': 700,
    });
    await tester
        .pumpWidget(const MaterialApp(home: IncidenciasSyncScreen()));
    await _pumps(tester);

    await tester.tap(find.text('Aprobar'));
    await _pumps(tester, 6);
    expect(find.text('Aprobar incidencia'), findsOneWidget);
    expect(
        find.textContaining('Hubo un problema al sincronizar'),
        findsWidgets,
        reason: 'el diálogo dice el error traducido (el '
            'otro acierto es el «Motivo:» de la fila, que '
            'ya lo decía traducido)');
    expect(find.textContaining('PostgrestException'), findsNothing,
        reason: 'el error crudo no llega al diálogo');
    await tester.tap(find.text('Cancelar'));
    await _pumps(tester, 4);
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });
}
