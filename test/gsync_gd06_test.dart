/// Test 1.39 (Argón GSYNC-PANTALLA GD-06) — decidir
/// sobre dinero exige ver de quién y cuánto.
///
/// La fila fallida se titulaba solo con el tipo genérico
/// («Pago de mensualidad») y el diálogo de cancelar
/// preguntaba «¿Cancelar esta operación (tipo)?» sin
/// cliente, sin monto y sin decir el efecto local. La
/// corrección compone la línea de contexto (cliente ·
/// monto con fmtMonto, desde detallesDeOp) en la fila
/// fallida y en las recientes de dinero, y el diálogo
/// repite ese resumen y declara «se borrará también de
/// este teléfono».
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
      await File(p.join(dir, 'test_gd06.db$suf')).delete();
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
    'op_uuid': 'op-gd06-rev',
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
    LocalDb.nombreArchivoDbForzado = 'test_gd06.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('gd06_docs');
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
      'GD-06: la fila fallida de dinero dice cliente · '
      'monto, y el diálogo de cancelar repite el resumen '
      'y el efecto local', (tester) async {
    await _sesion(tester, 'jc@ironbody.local', 735772141);
    final db = await LocalDb.instance.db;
    await db.insert('clientes', {
      'id': 7,
      'data': jsonEncode(
          {'id': 7, 'nombre': 'Ana Prueba', 'estado': 'activo'}),
      'sync_seq': 500,
    });
    await db.insert('ops_queue', {
      'op_uuid': 'op-gd06-pago',
      'tipo': 'pago_mensual',
      'payload': jsonEncode({'cliente_id': 7, 'monto': 2000}),
      'estado': 'error',
      'error': 'fallo de mentira',
      'creada_ts': '2026-11-20T09:38:00.000-04:00',
    });
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);

    // La fila de «Qué falló» nombra de quién y cuánto.
    final ctx = find.textContaining('Ana Prueba · 2.000 CUP');
    await tester.scrollUntilVisible(ctx, 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);
    expect(ctx, findsOneWidget,
        reason: 'la fila fallida de dinero lleva su '
            'línea de contexto (cliente · monto con '
            'fmtMonto)');

    // El diálogo de cancelar repite el resumen y dice
    // el efecto local.
    await tester.tap(find.byTooltip('Cancelar').first);
    await _pumps(tester, 6);
    expect(find.textContaining('Ana Prueba · 2.000 CUP'),
        findsWidgets,
        reason: 'el diálogo repite el mismo resumen');
    expect(
        find.textContaining('se borrará también de este teléfono'),
        findsOneWidget,
        reason: 'el efecto local queda explícito antes '
            'de confirmar');
    // Fusión 1.39 (costura Nº22 ↔ GD-06): la op es de
    // dinero y la sesión es del dueño, así que el diálogo
    // que se abre es el de descarte de dinero del Nº22 —
    // que tras la fusión repite el mismo resumen y la
    // misma frase (verificado por las dos expectativas de
    // arriba) — y se abandona con su botón «Volver» (en la
    // rama GS/GD sola era el «Cancelar» del confirmar
    // genérico).
    await tester.tap(find.text('Volver'));
    await _pumps(tester, 4);
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });
}
