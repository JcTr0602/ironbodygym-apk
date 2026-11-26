/// Y4 · X5-03 (BAJA, defensa en profundidad): el buscador de
/// clientes de Premios (`PremiosClientesTab._buscarReal`) leía el
/// espejo sin `esVistaProtegida` y pintaba el teléfono; su único
/// montaje es solo-dueño, así que no hay fuga viva — pero la
/// superficie queda blindada como el resto: para un no-dueño, un
/// cliente protegido NO aparece en la lista (ni su nombre ni su
/// teléfono); para el dueño aparece como siempre.
///
/// Rojo en la base: con sesión de entrenador, el protegido
/// sembrado en el espejo se pintaba con su teléfono.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/panel_premios_clientes.dart';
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

Future<void> _sembrarEspejo() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_yunque_xmenores_x503.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  await db.insert('clientes', {
    'id': 501,
    'data': jsonEncode({
      'id': 501,
      'nombre': 'Protegido X503',
      'telefono': '59990001',
      'estado': 'activo',
      'protegido': 1,
    }),
    'sync_seq': 1,
  });
  await db.insert('clientes', {
    'id': 502,
    'data': jsonEncode({
      'id': 502,
      'nombre': 'Visible X503',
      'telefono': '59990002',
      'estado': 'activo',
      'protegido': 0,
    }),
    'sync_seq': 2,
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
  LocalDb.nombreArchivoDbForzado = 'test_yunque_xmenores_x503.db';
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

  testWidgets('X5-03: para un entrenador el protegido no aparece '
      'ni con nombre ni con teléfono', (tester) async {
    await tester.runAsync(_sembrarEspejo);
    await _sesionFalsa('gabriel@ironbody.local');
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: PremiosClientesTab())));
    await _drenar(tester);
    // E1-G3: la superficie se blindó un nivel más arriba
    // — la guarda de pantalla G13-06 niega la pestaña
    // entera al no-dueño («Solo el dueño administra los
    // premios.») antes de listar a nadie. El contrato
    // X5-03 (el protegido no se filtra a un entrenador)
    // se verifica contra esa guarda; el filtro
    // esVistaProtegida de _buscarReal queda como defensa
    // en profundidad tras ella.
    expect(find.text('Solo el dueño administra los premios.'),
        findsOneWidget);
    expect(find.text('Visible X503'), findsNothing);
    expect(find.text('Protegido X503'), findsNothing,
        reason: 'esVistaProtegida también manda en el buscador '
            'de Premios (defensa en profundidad)');
    expect(find.text('59990001'), findsNothing);
    expect(find.text('59990002'), findsNothing);
  });

  testWidgets('X5-03: para el dueño el protegido aparece como '
      'siempre', (tester) async {
    await tester.runAsync(_sembrarEspejo);
    await _sesionFalsa('jc@ironbody.local');
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: PremiosClientesTab())));
    await _drenar(tester);
    expect(find.text('Protegido X503'), findsOneWidget);
    expect(find.text('59990001'), findsOneWidget);
  });
}
