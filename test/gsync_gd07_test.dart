/// Test 1.39 (Argón GSYNC-PANTALLA GD-07) — la tarjeta
/// de Fotos deja de ser mueble y deja de duplicar.
///
/// _tarjetaFotos se invocaba incondicional y con total
/// 0 pintaba «Fotos · Al día» sin toque (tarjeta muerta,
/// contra la regla de ceros); contaba y listaba también
/// las fotos en error, que ya salen en «Qué falló»; y
/// existían dos tarjetas más que duplicaban esa
/// sección (fotos de incidencias y comprobantes en
/// error). La corrección: la tarjeta solo sale con
/// fotos por subir o sin verificar, su pastilla y su
/// lista ya no incluyen las de error, y las dos
/// tarjetas duplicadas desaparecen.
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
      await File(p.join(dir, 'test_gd07.db$suf')).delete();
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
    'op_uuid': 'op-gd07-rev',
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
    LocalDb.nombreArchivoDbForzado = 'test_gd07.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('gd07_docs');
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

  Future<void> sembrarFoto(WidgetTester tester,
      {required String uuid, required String estado}) async {
    final db = await LocalDb.instance.db;
    await db.insert('fotos_cola', {
      'op_uuid': uuid,
      'tipo': 'original',
      'cliente_id': 7,
      'suplemento_id': null,
      'ruta_local': '/tmp/$uuid.jpg',
      'estado': estado,
      'intentos': 0,
      'creado_en': '2026-11-20T09:00:00.000-04:00',
      'actualizado_en': '2026-11-20T09:00:00.000-04:00',
    });
  }

  Future<void> sembrarCliente() async {
    final db = await LocalDb.instance.db;
    await db.insert('clientes', {
      'id': 7,
      'data': jsonEncode(
          {'id': 7, 'nombre': 'Ana Prueba', 'estado': 'activo'}),
      'sync_seq': 500,
    });
  }

  testWidgets(
      'GD-07: sin fotos por subir, la tarjeta «Fotos» no '
      'existe (nada de «Al día» muerta)', (tester) async {
    await _sesion(tester, 'jc@ironbody.local', 735772141);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);
    expect(find.text('Fotos'), findsNothing,
        reason: 'con total 0 y el estado verificado, la '
            'tarjeta de fotos no se pinta');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });

  testWidgets(
      'GD-07: una foto SOLO en error no resucita la '
      'tarjeta: vive en «Qué falló»', (tester) async {
    await _sesion(tester, 'jc@ironbody.local', 735772141);
    await sembrarCliente();
    await sembrarFoto(tester, uuid: 'foto-gd07-error', estado: 'error');
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);
    expect(find.text('Fotos'), findsNothing,
        reason: 'la tarjeta de la cola de fotos ya no '
            'cuenta las de error');
    final fila = find.textContaining('Foto de Ana Prueba');
    await tester.scrollUntilVisible(fila, 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);
    expect(fila, findsOneWidget,
        reason: 'la foto en error se lista en «Qué '
            'falló», su único sitio');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });

  testWidgets(
      'GD-07: con una foto pendiente, la tarjeta sale y '
      'su pastilla no anuncia errores', (tester) async {
    await _sesion(tester, 'jc@ironbody.local', 735772141);
    await sembrarCliente();
    await sembrarFoto(tester,
        uuid: 'foto-gd07-pend', estado: 'pendiente');
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);
    final tarjeta = find.text('Fotos');
    await tester.scrollUntilVisible(tarjeta, 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);
    expect(tarjeta, findsOneWidget);
    // 1.54 Diferencial (a) P-05: la pastilla omite el
    // contador en cero: dice «1 por subir», no
    // «1 pendientes · 0 subiendo».
    expect(find.textContaining('por subir'), findsOneWidget);
    expect(find.textContaining('con error'), findsNothing,
        reason: 'la pastilla ya no mezcla las fotos en '
            'error (viven en «Qué falló»)');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });
}
