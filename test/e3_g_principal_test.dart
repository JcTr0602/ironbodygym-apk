/// E3-G (dirección G-A «Primero la mano, después el
/// dinero», aprobada por Jc el 2026-11-26) — costura
/// de la CÁSCARA ensamblada de Gestión con la
/// organización nueva, a viewport de teléfono real
/// (390×800 dp): se toca CADA destino de la barra de
/// pilares y se afirma la pantalla visible, y al
/// volver al Mostrador la cáscara sigue entera.
///
/// ALCANCE (limitación del arnés, demostrada contra
/// la base en la pieza de la 1.39): el arnés de la
/// Home ensamblada no aterriza _cargar bajo FakeAsync
/// — la Home se queda en su estado esqueleto (clave
/// home-cargando-esqueleto), idéntico sobre la base
/// prístina. Por eso la composición G-A con datos se
/// fija donde sí es alcanzable (la bandeja directa y
/// los contratos de fuente, en
/// test/e3_g_bandeja_conteo_test.dart) y en el banco
/// del cierre; aquí se fija la costura de la cáscara:
/// marco, Dock del rol, frescura dicha una vez y
/// navegación por los 4 pilares sin desborde.
/// El arnés solo sostiene UNA Home por archivo (la
/// segunda hereda los bloqueos de BD de la primera):
/// el entrenador vive en
/// test/e3_g_principal_entrenador_test.dart.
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

String _jwtDeMentira(String email, int telegramId) {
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

Future<void> _fijarSesionDueno() async {
  final sesion = jsonEncode({
    'access_token': _jwtDeMentira('jctr0602@ironbody.gym', 735772141),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000aa',
      'aud': 'authenticated',
      'email': 'jctr0602@ironbody.gym',
      'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
      'user_metadata': {'nombre': 'Jc', 'telegram_id': 735772141},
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

Future<void> _drenar(WidgetTester tester) async {
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(seconds: 1));
  });
  await _avanzarTiempo(tester);
}

/// Toca un pilar de la barra y deja que su pantalla
/// se asiente (el mismo gesto de la matriz de
/// compuertas de la casa).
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

  testWidgets('dueño · costura de la cáscara a 390×800: '
      'los 4 pilares abren su pantalla y el Mostrador '
      'vuelve entero', (tester) async {
    await tester.runAsync(() async {
      await _fijarSesionDueno();
    });
    // Viewport de teléfono real: 390×800 dp.
    tester.view.physicalSize = const Size(1170, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await _avanzarTiempo(tester);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pump(const Duration(milliseconds: 300));
    await _descartarDialogos(tester);

    // El Mostrador abre la cáscara: esqueleto del
    // arnés, frescura dicha UNA vez y Dock del dueño.
    expect(find.byKey(const ValueKey('home-cargando-esqueleto')),
        findsOneWidget,
        reason: 'el arnés deja la Home en su esqueleto '
            '(limitación preexistente, ver cabecera)');
    expect(find.byKey(const ValueKey('home-act')), findsOneWidget,
        reason: 'la sync se dice una sola vez en la '
            'pantalla (regla de la casa, también en G-A)');
    expect(find.byType(DockMostrador), findsOneWidget);
    expect(find.text('Cobrar'), findsOneWidget,
        reason: '«Cobrar» sigue primario en el Dock');
    expect(find.text('Negocio'), findsOneWidget,
        reason: 'el cuarto pilar del dueño dice Negocio');

    // Cada destino de la barra abre SU pantalla.
    await _irAPilar(tester, 'pilar-tab-clientes');
    expect(find.byType(PilarClientes), findsOneWidget,
        reason: 'el pilar Clientes abre su pantalla');
    expect(tester.takeException(), isNull);

    await _irAPilar(tester, 'pilar-tab-tienda');
    expect(find.byType(PilarTienda), findsOneWidget,
        reason: 'el pilar Tienda abre su pantalla');
    expect(tester.takeException(), isNull);

    await _irAPilar(tester, 'pilar-tab-negocio');
    expect(find.byType(PilarNegocio), findsOneWidget,
        reason: 'el pilar Negocio abre su pantalla');
    expect(tester.takeException(), isNull);

    // Y de vuelta: el Mostrador sigue montado y sano.
    await _irAPilar(tester, 'pilar-tab-mostrador');
    expect(find.byKey(const ValueKey('home-cargando-esqueleto')),
        findsOneWidget,
        reason: 'al volver, el Mostrador sigue en su '
            'sitio (la cáscara no se desarma)');
    expect(find.byType(DockMostrador), findsOneWidget);
    expect(tester.takeException(), isNull,
        reason: 'la cáscara no desborda a 390×800 en '
            'ningún pilar');

    await _drenar(tester);
  });
}
