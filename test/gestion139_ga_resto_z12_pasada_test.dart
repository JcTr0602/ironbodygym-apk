/// Gestión 1.39 · G-A-13 — la pasada de avisos de Listas
/// registra los sin-teléfono POR ID: dos homónimos sin
/// teléfono cuentan 2 en el resumen y no nace el «sin
/// avisar» fantasma (con el registro por nombre, el segundo
/// homónimo no entraba y el resumen lo contaba como
/// pendiente).
///
/// Arnés: el de venc_136_listas_test (BD FFI propia, fuentes
/// Roboto, sesión forjada, espejo sembrado por upsertMirror).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/listas.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String _jwtFalso() {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000e6',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': 'jc@ironbody.local',
    'role': 'authenticated',
    'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
  });
  return '$header.$payload.firma';
}

Future<void> _drenar(WidgetTester tester,
    {int vueltas = 12, int ms = 100}) async {
  for (var i = 0; i < vueltas; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration(milliseconds: ms));
    });
    await tester.pump(const Duration(milliseconds: 50));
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
    LocalDb.nombreArchivoDbForzado = 'test_ga_resto_z12_pasada.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('z12_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (_, __) {}));
    final sesion = jsonEncode({
      'access_token': _jwtFalso(),
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'refresh-x',
      'user': {
        'id': '00000000-0000-0000-0000-0000000000e6',
        'aud': 'authenticated',
        'email': 'jc@ironbody.local',
        'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
        'user_metadata': <String, dynamic>{},
        'created_at': '2024-01-01T00:00:00.000Z',
      },
    });
    await Supabase.instance.client.auth.setInitialSession(sesion);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    for (final suf in ['', '-wal', '-shm']) {
      try {
        await File(p.join(dir, 'test_ga_resto_z12_pasada.db$suf'))
            .delete();
      } catch (_) {}
    }
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  testWidgets(
      'G-A-13: dos homónimos sin teléfono cuentan 2 en el '
      'resumen de la pasada, sin pendiente fantasma',
      (tester) async {
    final hoy = ahoraHabana();
    Future<void> cli(int id, DateTime hasta) async {
      await tester.runAsync(() async {
        await LocalDb.instance.upsertMirror('clientes', id, {
          'id': id,
          'nombre': 'Ana Repetida',
          'estado': 'activo',
          'activo': 1,
          'pagado_hasta': _iso(hasta),
          'fecha_inscripcion': '2026-01-01',
        }, id);
      });
    }

    await cli(1, hoy.subtract(const Duration(days: 5)));
    await cli(2, hoy.subtract(const Duration(days: 6)));

    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: ListasScreen(inicial: 2, embebida: true),
    ));
    await _drenar(tester);

    // El botón de la pasada sobre la pestaña de atrasados.
    final boton = find.textContaining('sin avisar de esta pestaña');
    expect(boton, findsOneWidget,
        reason: 'la pestaña ofrece avisar a los 2 sin avisar');
    await tester.tap(boton);
    await _drenar(tester, vueltas: 6);

    // El resumen: 2 sin teléfono, nombrados dos veces (uno
    // por homónimo), y NINGÚN «sin avisar» fantasma.
    expect(find.textContaining('2 sin teléfono'), findsOneWidget,
        reason: 'cada homónimo sin teléfono cuenta por su id');
    expect(find.textContaining('1 sin avisar'), findsNothing,
        reason: 'sin pendiente fantasma: los 2 quedaron '
            'contados como sin teléfono');
    expect(tester.takeException(), isNull);
  });
}
