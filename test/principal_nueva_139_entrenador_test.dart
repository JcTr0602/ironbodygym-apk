/// 1.39 — Principal NUEVA: la Home ensamblada del
/// ENTRENADOR a 420×800 (el segundo rol y el segundo
/// viewport; el dueño a 360 vive en
/// principal_nueva_139_test.dart).
///
/// Archivo separado a propósito: el arnés de la Home
/// ensamblada solo sostiene UNA Home por archivo (la
/// segunda hereda los bloqueos de BD de la primera y
/// se arrastra hasta el timeout — medido en la
/// corrida de esta pieza; fase4_mostrador_test, el
/// arnés histórico de la casa, también trae una).
///
/// ALCANCE: el mismo de principal_nueva_139_test —
/// _cargar no aterriza bajo FakeAsync (limitación
/// preexistente, idéntica sobre la base 79ab3f4) y la
/// Home se queda en su esqueleto; se fija el montaje
/// del marco con SU Dock (cuarto pilar «Mi Caja») y
/// la ausencia de desborde a 420 dp.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/home.dart';
import 'package:ironbody_gym/ui/marco.dart';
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

  testWidgets('entrenador · la Home monta a 420×800 '
      'con SU Dock (Mi Caja) y sin desborde',
      (tester) async {
    await tester.runAsync(() async {
      await _fijarSesionEntrenador();
    });
    tester.view.physicalSize = const Size(1260, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await _avanzarTiempo(tester);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('home-cargando-esqueleto')),
        findsOneWidget,
        reason: 'el arnés deja la Home en su esqueleto '
            '(limitación preexistente)');
    expect(find.byType(DockMostrador), findsOneWidget);
    expect(find.text('Mi Caja'), findsOneWidget,
        reason: 'el Dock del entrenador trae su cuarto '
            'pilar, no el del dueño');
    expect(find.text('Negocio'), findsNothing,
        reason: 'el cuarto pilar del dueño no es el '
            'del entrenador');
    expect(tester.takeException(), isNull,
        reason: 'el marco del entrenador no desborda '
            'a 420 dp');

    // Drenaje del harness (contrato de la Home).
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    await _avanzarTiempo(tester);
  });
}
