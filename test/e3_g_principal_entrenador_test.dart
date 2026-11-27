/// E3-G (G-A) — costura de la cáscara ensamblada del
/// ENTRENADOR a viewport de teléfono real (360×800
/// dp): los 4 pilares abren su pantalla y el
/// Mostrador del entrenador vuelve entero, con SU
/// Dock y SU cuarto pilar («Mi Caja»).
///
/// Archivo separado del dueño a propósito: el arnés
/// de la Home ensamblada solo sostiene UNA Home por
/// archivo (la segunda hereda los bloqueos de BD de
/// la primera y muere por timeout — medido en la
/// pieza de la 1.39). El ALCANCE es el de la
/// cabecera de test/e3_g_principal_test.dart: el
/// arnés no aterriza _cargar bajo FakeAsync y la
/// Home queda en su esqueleto; la composición G-A
/// con datos se fija en la bandeja directa, los
/// contratos de fuente y el banco del cierre.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/home.dart';
import 'package:ironbody_gym/ui/marco.dart';
import 'package:ironbody_gym/ui/pilar_clientes.dart';
import 'package:ironbody_gym/ui/pilar_negocio.dart';
import 'package:ironbody_gym/ui/pilar_tienda.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtDeMentira(String email) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000aa',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesionEntrenador() async {
  final sesion = jsonEncode({
    'access_token': _jwtDeMentira('gabriel@ironbody.gym'),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000aa',
      'aud': 'authenticated',
      'email': 'gabriel@ironbody.gym',
      'app_metadata': {
        'telegram_id': 1403501391,
        'provider': 'email'
      },
      'user_metadata': {
        'nombre': 'Gabriel',
        'telegram_id': 1403501391
      },
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

Future<void> _avanzarTiempo(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(seconds: 11));
  }
}

Future<void> _descartarDialogos(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    if (find.byType(AlertDialog).evaluate().isEmpty) break;
    Navigator.of(tester.element(find.byType(HomeScreen)))
        .popUntil((r) => r.isFirst);
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Future<void> _irAPilar(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
  await _descartarDialogos(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  setUp(() async {
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  testWidgets('entrenador · costura de la cáscara a '
      '360×800: los 4 pilares abren su pantalla y el '
      'Mostrador vuelve entero', (tester) async {
    await tester.runAsync(() async {
      await _fijarSesionEntrenador();
    });
    // Viewport de teléfono real: 360×800 dp.
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await _avanzarTiempo(tester);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pump(const Duration(milliseconds: 300));
    await _descartarDialogos(tester);

    expect(find.byKey(const ValueKey('home-cargando-esqueleto')),
        findsOneWidget,
        reason: 'el arnés deja la Home en su esqueleto '
            '(limitación preexistente)');
    expect(find.byType(DockMostrador), findsOneWidget);
    expect(find.text('Mi Caja'), findsOneWidget,
        reason: 'el cuarto pilar del entrenador es el '
            'suyo, no el del dueño');
    expect(find.text('Negocio'), findsNothing);

    await _irAPilar(tester, 'pilar-tab-clientes');
    expect(find.byType(PilarClientes), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _irAPilar(tester, 'pilar-tab-tienda');
    expect(find.byType(PilarTienda), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _irAPilar(tester, 'pilar-tab-negocio');
    expect(find.byType(PilarNegocio), findsOneWidget,
        reason: 'el pilar del entrenador (su caja) '
            'abre su pantalla');
    expect(tester.takeException(), isNull);

    await _irAPilar(tester, 'pilar-tab-mostrador');
    expect(find.byKey(const ValueKey('home-cargando-esqueleto')),
        findsOneWidget,
        reason: 'al volver, el Mostrador del '
            'entrenador sigue en su sitio');
    expect(find.byType(DockMostrador), findsOneWidget);
    expect(tester.takeException(), isNull,
        reason: 'la cáscara del entrenador no desborda '
            'a 360×800 en ningún pilar');

    // Drenaje del harness (contrato de la Home).
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    await _avanzarTiempo(tester);
  });
}
