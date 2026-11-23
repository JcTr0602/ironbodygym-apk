/// 1.39 — Principal NUEVA de Gestión (diseño híbrido
/// adjudicado por Jarvis sobre las 2 propuestas de
/// Gemini; decisión de Jc 2026-11-22: va en la 1.39 y
/// se juzga en la práctica). Tests de costura de la
/// composición nueva sobre la Home ENSAMBLADA, a
/// viewport de teléfono real (360×800 y 420×800):
///
/// - La Home ensamblada monta en ambos roles y a
///   ambos viewports sin desborde (hasta donde el
///   arnés alcanza: ver ALCANCE).
/// - La bandeja «Por Decidir» directa: el arqueo con
///   su botón «Liquidar Arqueo» va ARRIBA de las filas
///   y las filas de Pomos/Adelantos ya no existen (su
///   único sitio es el Buzón, decisión de Jc).
/// - Contratos de fuente de la composición nueva: las
///   piezas del híbrido existen (tira segmentada, Par
///   Operativo, tarjeta «Mostrador al día», Buzón con
///   `partes` entero), la puerta suelta de datos se
///   jubiló y el cierre imprime el mapa de grupos.
///
/// ALCANCE (limitación del arnés, DEMOSTRADA contra
/// la base): el arnés de la Home ensamblada no
/// aterriza _cargar bajo FakeAsync — la Home se queda
/// en su estado esqueleto (clave
/// home-cargando-esqueleto). NO es un defecto de esta
/// pieza: test/fase4_mostrador_test.dart, el arnés
/// histórico de la casa, FALLA IDÉNTICO sobre la base
/// prístina 79ab3f4 (misma aserción, hoy-turnos
/// ausente tras el esqueleto; logs de contraste en
/// ~/workspace/cola-123/gestion/139_principal_nueva/
/// logs/test_fase4_base.log y test_fase4_mio.log).
/// Por eso las costuras de la Home ensamblada se
/// limitan aquí a lo que el arnés SÍ alcanza (marco,
/// Dock, esqueleto sin desborde en ambos roles y
/// viewports); la composición en cero y con datos se
/// prueba donde sí es alcanzable: la bandeja directa,
/// los getters puros del Buzón (correcciones_e3) y
/// los contratos de fuente — y en dispositivo, con el
/// demo capturado de esta pieza y el banco del cierre
/// sobre el binario final.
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

Future<void> _fijarSesion(
    String email, int telegramId, String nombre) async {
  final sesion = jsonEncode({
    'access_token': _jwtDeMentira(email, telegramId),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000aa',
      'aud': 'authenticated',
      'email': email,
      'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
      'user_metadata': {'nombre': nombre, 'telegram_id': telegramId},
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

Future<void> _abrirHome(WidgetTester tester, double anchoDp) async {
  tester.view.physicalSize = Size(anchoDp * 3, 2400);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
  await _avanzarTiempo(tester);
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(seconds: 2));
  });
  await tester.pump(const Duration(milliseconds: 300));
  await _descartarDialogos(tester);
}

Future<void> _drenar(WidgetTester tester) async {
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(seconds: 1));
  });
  await _avanzarTiempo(tester);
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

  // La Home ensamblada en el arnés se queda en su
  // esqueleto (ver ALCANCE en la cabecera: limitación
  // preexistente, idéntica sobre la base). Lo que sí
  // se fija aquí: el marco monta, el Dock del rol
  // pinta, la frescura se dice una vez y nada desborda
  // a viewport real en ninguno de los dos roles.
  testWidgets('dueño · la Home monta a 360×800: marco, '
      'Dock de 6 y esqueleto sin desborde', (tester) async {
    await tester.runAsync(() async {
      await _fijarSesion(
          'jctr0602@ironbody.gym', 735772141, 'Jc');
    });
    await _abrirHome(tester, 360);
    expect(find.byKey(const ValueKey('home-cargando-esqueleto')),
        findsOneWidget,
        reason: 'el arnés deja la Home en su esqueleto '
            '(limitación preexistente, ver cabecera)');
    // La frescura se dice una sola vez (la línea de
    // contexto), como manda la regla de la casa.
    expect(find.byKey(const ValueKey('home-act')), findsOneWidget);
    expect(find.byType(DockMostrador), findsOneWidget);
    expect(find.text('Cobrar'), findsOneWidget);
    expect(tester.takeException(), isNull,
        reason: 'el marco de la principal nueva no '
            'desborda a 360 dp');
    await _drenar(tester);
  });

  // El segundo rol y el segundo viewport viven en
  // test/principal_nueva_139_entrenador_test.dart, y
  // la bandeja directa + los contratos en
  // test/principal_nueva_139_bandeja_test.dart: el
  // arnés de la Home ensamblada solo sostiene UNA
  // Home por archivo (la segunda hereda los bloqueos
  // de BD de la primera y se arrastra hasta el
  // timeout — medido en la corrida de esta pieza;
  // fase4, el arnés histórico, también trae una).

}
