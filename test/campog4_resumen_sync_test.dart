/// 1.37 (CAMPO-G4, reporte de Jc 2026-11-19) — fuera el
/// bloque «Resumen y detalle» del pie de Sincronización:
/// las tarjetas «Bajados/Subidos · Total: …» y el subtítulo
/// «Atención requerida · ↓ 0 · ↑ 3» se contradecían en la
/// misma pantalla (los 3 de «↑» ya habían subido y abajo
/// decía «No tienes operaciones por subir») y eran jerga
/// de diagnóstico que el propio dueño no sabía que existía.
/// En su lugar, UNA línea comprensible con el dato real:
/// «Última sincronización: <hora> · todo subido».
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
      await File(p.join(dir, 'test_campog4.db$suf')).delete();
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
    LocalDb.nombreArchivoDbForzado = 'test_campog4.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('campog4_docs');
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

  group('textoLineaUltimaSync (pura)', () {
    test('sin sello: lo dice, sin inventar hora', () {
      expect(
          textoLineaUltimaSync(horaCorta: null, pendientes: 0, fallidos: 0),
          'Aún no se ha sincronizado en este teléfono');
    });

    test('todo subido: la línea del reporte de Jc', () {
      expect(
          textoLineaUltimaSync(
              horaCorta: '14:11', pendientes: 0, fallidos: 0),
          'Última sincronización: 14:11 · todo subido');
    });

    test('con pendientes: los nombra como por subir', () {
      expect(
          textoLineaUltimaSync(
              horaCorta: '14:11', pendientes: 2, fallidos: 0),
          'Última sincronización: 14:11 · 2 por subir');
    });

    test('con fallidos manda la revisión sobre lo pendiente', () {
      expect(
          textoLineaUltimaSync(
              horaCorta: '14:11', pendientes: 2, fallidos: 1),
          'Última sincronización: 14:11 · 1 por revisar');
    });
  });

  testWidgets(
      'la pantalla ya no enseña «Bajados»/«Subidos» ni '
      'flechas de conteo, y sí la línea comprensible',
      (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sesionDueno(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);

    expect(find.textContaining('Última sincronización:'), findsNothing,
        reason: 'sin sello de sync buena no hay línea que '
            'decir: el héroe ya lo dice');
    expect(find.text('Aún no se ha sincronizado en este teléfono'),
        findsOneWidget,
        reason: 'una sola vez en toda la pantalla: la del '
            'héroe, sin duplicarla en la línea nueva');
    expect(find.text('Bajados'), findsNothing);
    expect(find.text('Subidos'), findsNothing);
    expect(find.textContaining('↑'), findsNothing,
        reason: 'ningún conteo con flechas sobrevive en la '
            'pantalla principal');
    expect(find.textContaining('↓'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });
}
