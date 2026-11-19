/// 1.37 (ASYNC-04, SYNC-05a/b adjudicado) — la cubeta
/// `incidencias_local` en error se NOMBRA en «Qué falló» y
/// héroe y sección salen de UNA sola fuente.
///
/// El hueco: conteoTrabajoFueraCola contaba las incidencias
/// locales en error dentro de `incidenciasEnError` (la foto
/// del motor decía que había trabajo fallido) pero la
/// pantalla solo nombraba fotos de incidencias: el número
/// no se podía reconciliar con ninguna fila. Aquí se fija:
/// - la suma única (pura) de las cinco cubetas;
/// - la lectura LocalDb.incidenciasLocalesEnError;
/// - el widget: héroe dice 2 (op + incidencia local) y la
///   sección nombra las dos, la incidencia con su acción.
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
      await File(p.join(dir, 'test_async04.db$suf')).delete();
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
    LocalDb.nombreArchivoDbForzado = 'test_async04.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('async04_docs');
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

  test('totalFallidosUnificado suma las cinco cubetas', () {
    expect(
        totalFallidosUnificado(
          opsFallidas: 2,
          fotosError: 1,
          comprobantesError: 1,
          fotosIncidenciasError: 1,
          incidenciasLocalesError: 1,
        ),
        6);
    expect(
        totalFallidosUnificado(
          opsFallidas: 0,
          fotosError: 0,
          comprobantesError: 0,
          fotosIncidenciasError: 0,
          incidenciasLocalesError: 0,
        ),
        0);
  });

  test('incidenciasLocalesEnError devuelve solo las de sync en error',
      () async {
    final db = await LocalDb.instance.db;
    await db.insert('incidencias_local', {
      'id': 'inc-error',
      'tipo': 'sync',
      'descripcion': 'Fuga en el baño',
      'estado': 'pendiente',
      'creada_por': 'Jc',
      'creada_en': '2026-11-18T09:00:00.000-04:00',
      'sync_estado': 'error',
      'sync_error': 'sin conexión al subir',
    });
    await db.insert('incidencias_local', {
      'id': 'inc-ok',
      'tipo': 'sync',
      'descripcion': 'Otra incidencia sana',
      'estado': 'pendiente',
      'creada_por': 'Jc',
      'creada_en': '2026-11-18T09:05:00.000-04:00',
      'sync_estado': 'synced',
    });
    final filas = await LocalDb.instance.incidenciasLocalesEnError();
    expect(filas.map((f) => '${f['id']}').toList(), ['inc-error']);
    // Y el conteo fuera de cola ya la contaba: la fila que
    // aquí se nombra es la misma unidad que él sumaba.
    final conteo = await LocalDb.instance.conteoTrabajoFueraCola();
    expect(conteo.incidenciasEnError, 1);
  });

  testWidgets(
      'el héroe dice 2 y «Qué falló» nombra la op y la '
      'incidencia local, con su acción «Abrir»',
      (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      final db = await LocalDb.instance.db;
      await db.insert('ops_queue', {
        'op_uuid': 'op-error-async04',
        'tipo': 'pago_mensual',
        'payload': jsonEncode({'cliente_id': 7}),
        'estado': 'error',
        'error': 'sin conexión',
        'creada_ts': '2026-11-18T08:00:00.000-04:00',
      });
      await db.insert('incidencias_local', {
        'id': 'inc-error-widget',
        'tipo': 'sync',
        'descripcion': 'Fuga en el baño',
        'estado': 'pendiente',
        'creada_por': 'Jc',
        'creada_en': '2026-11-18T09:00:00.000-04:00',
        'sync_estado': 'error',
        'sync_error': 'sin conexión al subir',
      });
    });
    await _sesionDueno(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);

    expect(find.text('Atención requerida'), findsOneWidget);
    expect(find.text('2 elementos fallaron y necesitan tu revisión'),
        findsOneWidget,
        reason: 'el héroe suma la op Y la incidencia local: '
            'la misma cifra que la sección nombra');

    await tester.scrollUntilVisible(find.text('Qué falló'), 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);
    expect(find.text('Qué falló'), findsOneWidget);
    expect(
        find.text('Son los 2 elementos del aviso de arriba: '
            'cada uno con su motivo y su acción.'),
        findsOneWidget);
    expect(find.text('Fuga en el baño'), findsOneWidget,
        reason: 'la incidencia local se nombra por su '
            'descripción, no como un número huérfano');
    expect(find.text('Abrir'), findsOneWidget,
        reason: 'su acción: abrir su detalle');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });
}
