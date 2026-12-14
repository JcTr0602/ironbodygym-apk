/// FIX-TIPOS-G41 — la Lupa y «Todas las secciones»
/// llevaban «Tipos de pago» y «Datos bancarios» a la
/// pantalla genérica «Ajustes» (confirmado en campo por
/// Jc): el destino es el Panel clásico (AdminScreen) con
/// la sección exacta abierta, porque los handlers de
/// tipos/bancarios viven en su estado.
///
/// Este cazador fija el mecanismo en su raíz:
/// - AdminScreen(seccionInicial: 'tipos') abre la
///   SeccionAjustesScreen con seccion 'tipos' en cuanto
///   la carga inicial completa (no antes: la sección
///   necesita _tipos y _bancarios ya aplicados).
/// - AdminScreen(seccionInicial: 'bancarios') abre la
///   de 'bancarios'.
/// - La apertura es UNA sola vez: al volver de la
///   sección, no se reabre sola.
/// - Sin seccionInicial, no se abre ninguna sección
///   (el comportamiento de siempre).
///
/// Arnés: el de papelera_pieza11_admin_test (Supabase
/// dummy, sesión falsa del dueño, BD ffi propia).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/admin.dart';
import 'package:ironbody_gym/ui/admin_secciones.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtFalso(String email, {int? telegramId}) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000dd',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {
      if (telegramId != null) 'telegram_id': telegramId,
      'provider': 'email',
    },
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesion(WidgetTester tester) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso('jc@ironbody.local', telegramId: 735772141),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000dd',
      'aud': 'authenticated',
      'email': 'jc@ironbody.local',
      'app_metadata': {
        'telegram_id': 735772141,
        'provider': 'email',
      },
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await tester.runAsync(() async {
    await Supabase.instance.client.auth.setInitialSession(sesion);
  });
}

const _nombreDb = 'test_fix_tipos_g41.db';

Future<void> _bdVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  try {
    await File(p.join(dir, _nombreDb)).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<bool> _esperarHasta(WidgetTester tester, Finder f,
    {int intentos = 60}) async {
  for (var i = 0; i < intentos; i++) {
    if (f.evaluate().isNotEmpty) return true;
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  return f.evaluate().isNotEmpty;
}

Future<void> _ciclos(WidgetTester tester, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder _seccion(String seccion) => find.byWidgetPredicate(
    (w) => w is SeccionAjustesScreen && w.seccion == seccion);

Future<void> _montarPanel(WidgetTester tester, {String? seccion}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.runAsync(_bdVacia);
  await _fijarSesion(tester);
  expect(AuthService().isOwner, isTrue);
  await tester.pumpWidget(
      MaterialApp(home: AdminScreen(seccionInicial: seccion)));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (args, events) {}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.llfbandit.app_links/messages'),
            (call) async => null);
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = _nombreDb;
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
  });

  testWidgets('seccionInicial «tipos»: tras la carga '
      'inicial se abre la sección de tipos', (tester) async {
    await _montarPanel(tester, seccion: 'tipos');
    expect(await _esperarHasta(tester, _seccion('tipos')), isTrue,
        reason: 'la sección «tipos» no se abrió tras la '
            'carga inicial del Panel');
    expect(_seccion('tipos'), findsOneWidget);
    expect(find.text('Guardar tipos de pago'), findsOneWidget,
        reason: 'la sección abierta es la de tipos de '
            'pago, con su guardado');
    // Drenaje de teardown (deuda cat. 10): un
    // temporizador de un disparo de las cargas del Panel
    // quedaba pendiente al desmontar y tapaba el verde.
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
  });

  testWidgets('seccionInicial «bancarios»: tras la carga '
      'inicial se abre la sección de bancarios',
      (tester) async {
    await _montarPanel(tester, seccion: 'bancarios');
    expect(await _esperarHasta(tester, _seccion('bancarios')),
        isTrue,
        reason: 'la sección «bancarios» no se abrió tras '
            'la carga inicial del Panel');
    expect(_seccion('bancarios'), findsOneWidget);
    expect(find.text('Guardar datos bancarios'), findsOneWidget,
        reason: 'la sección abierta es la de datos '
            'bancarios, con su guardado');
  });

  testWidgets('la sección inicial se abre UNA sola vez: '
      'al volver no se reabre sola', (tester) async {
    await _montarPanel(tester, seccion: 'tipos');
    expect(await _esperarHasta(tester, _seccion('tipos')), isTrue);
    await tester.pageBack();
    await _ciclos(tester);
    expect(find.byType(SeccionAjustesScreen), findsNothing,
        reason: 'al volver se está en el Panel, sin la '
            'sección encima');
    expect(find.byType(AdminScreen), findsOneWidget);
    // Ni con más ciclos (la recarga de configuración del
    // retorno y cualquier _cargar posterior) se reabre.
    await _ciclos(tester);
    expect(find.byType(SeccionAjustesScreen), findsNothing,
        reason: 'la sección inicial no se reabre sola');
  });

  testWidgets('sin seccionInicial no se abre ninguna '
      'sección', (tester) async {
    await _montarPanel(tester);
    expect(await _esperarHasta(tester, find.text('ESTACIÓN DIARIA')),
        isTrue,
        reason: 'el Panel no terminó de cargar');
    await _ciclos(tester);
    expect(find.byType(SeccionAjustesScreen), findsNothing,
        reason: 'sin sección pedida, el Panel se queda '
            'como siempre');
  });
}
