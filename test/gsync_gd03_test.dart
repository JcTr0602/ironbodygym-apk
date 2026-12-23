/// Test 1.39 (Argón GSYNC-PANTALLA GD-03) — la bajada
/// atascada y el error de corrida ya no viven tras el
/// pliegue.
///
/// _tarjetaBajada() y la banda del error de corrida solo
/// se renderizaban DENTRO del pliegue «Resumen y
/// detalle», que nace cerrado, y su subtítulo no
/// mencionaba ni el atasco ni la tabla atrasada: una
/// bajada atascada era invisible y se trabajaba con el
/// espejo viejo creyéndolo fresco. Ambos bloques salen
/// al primer nivel, bajo el botón de sincronizar; la
/// banda solo cuando el héroe no está ya diciendo ese
/// error como subtítulo.
///
/// Cazador: con el atasco persistido (meta
/// wm_sinverificar_pagos) y SIN abrir el pliegue, el
/// texto del atasco está presente y por ENCIMA del
/// control del pliegue; con una op fallida y el error de
/// corrida persistido, la banda del error
/// también. Arnés: el de async05.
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
      await File(p.join(dir, 'test_gd03.db$suf')).delete();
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
    LocalDb.nombreArchivoDbForzado = 'test_gd03.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('gd03_docs');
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
      'GD-03: con la tabla atascada, su tarjeta se ve al '
      'primer nivel, sin abrir el pliegue', (tester) async {
    await _sesionDueno(tester);
    await LocalDb.instance
        .setMeta('wm_sinverificar_pagos', 'seq=10 filas=1');
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);

    // 1.54 Diferencial (a) P-08: fuera la jerga («quedó
    // atascada al bajar»): el texto dice qué no se pudo
    // actualizar, en llano.
    final atasco =
        find.textContaining('No se pudieron actualizar los datos de');
    await tester.scrollUntilVisible(atasco, 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);
    expect(atasco, findsOneWidget,
        reason: 'la tarjeta de la bajada atascada existe '
            'fuera del pliegue cerrado');
    // 1.54 Diferencial (a) P-02: el pliegue «Resumen y
    // detalle» se retiró: la tarjeta está al primer nivel
    // porque ya no hay pliegue que la esconda.
    expect(find.text('Resumen y detalle'), findsNothing,
        reason: 'sin pliegue: todo lo accionable va al '
            'primer nivel');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });

  testWidgets(
      'GD-03: con una op fallida y el error de corrida '
      'persistido, la banda se ve al primer nivel',
      (tester) async {
    await _sesionDueno(tester);
    final db = await LocalDb.instance.db;
    await db.insert('ops_queue', {
      'op_uuid': 'op-gd03-error',
      'tipo': 'pago_mensual',
      'payload': jsonEncode({'cliente_id': 7, 'monto': 2000}),
      'estado': 'error',
      'error': 'fallo de mentira',
      'creada_ts': '2026-11-20T09:38:00.000-04:00',
    });
    await LocalDb.instance
        .setMeta('last_sync_error', 'bajada_incompleta');
    await LocalDb.instance
        .setMeta('last_sync_error_pierna', 'bajada');
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);

    // El héroe cuenta el fallido («1 elemento falló…»):
    // su subtítulo NO es el error de corrida, así que la
    // banda es la única que lo dice («La descarga quedó
    // incompleta…», la frase del error persistido).
    final banda = find.textContaining('La descarga quedó incompleta');
    await tester.scrollUntilVisible(banda, 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);
    expect(banda, findsWidgets);
    // 1.54 Diferencial (a) P-02: sin pliegue, la banda
    // del error de corrida es de primer nivel por
    // construcción.
    expect(find.text('Resumen y detalle'), findsNothing,
        reason: 'la banda no vive tras ningún pliegue');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });
}
