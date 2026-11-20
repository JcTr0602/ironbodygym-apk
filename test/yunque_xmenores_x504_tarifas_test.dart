/// Y4 · X5-04 (BAJA, defensa en profundidad): `TarifasScreen`
/// no tenía puerta de rol propia ni filtro de protegidos y lista
/// nombre + montos pactados + vigencia; todas sus puertas de
/// llegada son solo-dueño, así que no hay fuga viva — pero la
/// pantalla queda guardada como sus hermanas solo-dueño: para
/// un no-dueño pinta el estado «Solo el dueño» y no carga ni
/// muestra ninguna tarifa especial; para el dueño, lo de siempre.
///
/// Rojo en la base: con sesión de entrenador la pantalla pintaba
/// la tarifa especial sembrada con su monto.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/tarifas_especiales.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _sesionFalsa(String email) async {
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
    'app_metadata': {'provider': 'email'},
  });
  final sesion = jsonEncode({
    'access_token': '$header.$payload.firma-de-mentira',
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e6',
      'aud': 'authenticated',
      'email': email,
      'app_metadata': {'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

Future<void> _sembrar() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_yunque_xmenores_x504.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  await db.insert('clientes', {
    'id': 601,
    'data': jsonEncode({
      'id': 601,
      'nombre': 'Cliente Tarifa X504',
      'estado': 'activo',
    }),
    'sync_seq': 1,
  });
  await db.insert('tarifa_especial', {
    'id': 'tarifa-x504',
    'cliente_id': 601,
    'nombre': 'Pacto X504',
    'periodo': 'mensual',
    'monto_efectivo': 1234.0,
    'monto_transferencia': 2345.0,
    'vigente_desde': '2026-01-01',
    'vigente_hasta': '2099-01-01',
    'activa': 1,
    'creada_ts': '2026-10-26T08:00:00',
    'actualizada_ts': '2026-10-26T08:00:00',
  });
}

Future<void> _drenar(WidgetTester tester) async {
  for (var i = 0; i < 14; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  LocalDb.nombreArchivoDbForzado = 'test_yunque_xmenores_x504.db';
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => Directory.systemTemp.path);
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
  });

  testWidgets('X5-04: para un entrenador Tarifas pinta «Solo el '
      'dueño» y ninguna tarifa', (tester) async {
    await tester.runAsync(_sembrar);
    await _sesionFalsa('gabriel@ironbody.local');
    await tester.pumpWidget(
        const MaterialApp(home: TarifasScreen()));
    await _drenar(tester);
    expect(find.text('Solo el dueño'), findsOneWidget,
        reason: 'TarifasScreen tiene puerta de rol propia '
            '(defensa en profundidad)');
    expect(find.textContaining('Pacto X504'), findsNothing);
    expect(find.textContaining('Cliente Tarifa X504'), findsNothing);
    expect(find.textContaining('1234'), findsNothing);
  });

  testWidgets('X5-04: para el dueño Tarifas muestra la especial '
      'como siempre', (tester) async {
    // Viewport alto: la tarjeta especial vive bajo los precios
    // estándar y el ListView no construye lo que no se ve.
    tester.view.physicalSize = const Size(500, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(_sembrar);
    await _sesionFalsa('jc@ironbody.local');
    await tester.pumpWidget(
        const MaterialApp(home: TarifasScreen()));
    await _drenar(tester);
    expect(find.text('Solo el dueño'), findsNothing);
    expect(find.textContaining('Pacto X504'), findsOneWidget);
    expect(find.textContaining('Cliente Tarifa X504'), findsOneWidget);
  });
}
