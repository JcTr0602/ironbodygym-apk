/// Test 1.39 (Argón GSYNC-PANTALLA GD-05) — Reparar no
/// se contradice ni promete en el aire.
///
/// Con un fallo de sync persistido, la pantalla pintaba
/// el aviso rojo y acto seguido el verde «Todo está en
/// orden» (la condición del verde no excluía el error),
/// y el «Qué hacer» prometía reintentar la sincronización
/// y ejecutar la reparación desde una pantalla sin
/// ningún botón de sincronizar y sin botón de reparar
/// cuando la foto no traía hallazgos auto. La
/// corrección: el verde exige también que no haya
/// error vivo ni persistido, y las dos acciones
/// prometidas existen («Sincronizar ahora» y, sin
/// hallazgos auto, «Comprobar y reparar igual»).
///
/// Arnés: el de async05 (sesión falsa por
/// setInitialSession, BD ffi propia) + la costura
/// diagnosticoParaTest de la propia pantalla. El
/// control (sin error) va primero: el motor es un
/// singleton y su foto inicial nace limpia.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/reparar_sync.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/ui/cola.dart';
import 'package:ironbody_gym/ui/reparar_sync_screen.dart';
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
      await File(p.join(dir, 'test_gd05.db$suf')).delete();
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
    'op_uuid': 'op-gd05-rev',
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
    LocalDb.nombreArchivoDbForzado = 'test_gd05.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('gd05_docs');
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
      'GD-05 (control): sin error de sync, el verde sale '
      'y no hay botones de acción de error', (tester) async {
    await _sesion(tester, 'jc@ironbody.local', 735772141);
    await tester.pumpWidget(MaterialApp(
      home: RepararSyncScreen(
        diagnosticoParaTest: () async => const FotoAtascos(),
      ),
    ));
    await _pumps(tester);
    expect(find.textContaining('Todo está en orden'),
        findsOneWidget);
    expect(find.text('Sincronizar ahora'), findsNothing);
    expect(find.text('Comprobar y reparar igual'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });

  testWidgets(
      'GD-05: con el fallo persistido, Reparar NO pinta '
      'el verde y SÍ ofrece las acciones prometidas',
      (tester) async {
    await _sesion(tester, 'jc@ironbody.local', 735772141);
    await LocalDb.instance
        .setMeta('last_sync_error', 'bajada_incompleta');
    await LocalDb.instance
        .setMeta('last_sync_error_pierna', 'bajada');
    await LocalDb.instance
        .setMeta('last_sync_error_ts', '2026-11-24T10:00:00.000-04:00');
    // La foto del motor incorpora el aviso persistido a
    // currentStatus, que es lo que la pantalla lee.
    await tester.runAsync(() async {
      await SyncEngine.instance.fotoEstado();
    });
    await tester.pumpWidget(MaterialApp(
      home: RepararSyncScreen(
        diagnosticoParaTest: () async => const FotoAtascos(),
      ),
    ));
    await _pumps(tester);

    expect(find.textContaining('No se pudo sincronizar'),
        findsOneWidget,
        reason: 'el aviso rojo del fallo persistido sale');
    expect(find.textContaining('Todo está en orden'),
        findsNothing,
        reason: 'el verde no convive con el error: la '
            'pantalla no se contradice en dos colores');
    expect(find.text('Sincronizar ahora'), findsOneWidget,
        reason: 'la acción que el aviso promete '
            '(«reintenta la sincronización») existe');
    expect(find.text('Comprobar y reparar igual'),
        findsOneWidget,
        reason: 'con la foto sin nada auto-reparable, la '
            'reparación también se ofrece («ejecuta la '
            'reparación desde esta pantalla»)');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });
}
