/// 1.39 · G-G-02 (la cara del banco) + G-G-04 (autoprotección
/// de CentroControlScreen).
///
/// G-G-02: la app reconoce la sesión de «Prueba Banco»
/// (telegram −1003 o login «pruebabanco», AuthService.
/// esSesionBanco) y con ella (a) pinta la franja permanente
/// «CUENTA DE PRUEBA» en la principal, (b) el padrón
/// ofrecido (Directorio/Buscar) se recorta a los clientes
/// «Prueba Banco …». Los predicados son puros
/// (esTelegramBanco / esNombreClienteBanco /
/// padronOfrecibleBanco): la sesión entra como dato.
///
/// G-G-04: CentroControlScreen se autoprotege con el
/// patrón de las hermanas: sin dueño, «Solo el dueño ve
/// el centro de control.» y sin TabBar; con dueño, las
/// 4 pestañas de siempre.
///
/// Arnés: el de home_a_entregar_127 (sesión falsa por
/// setInitialSession con JWT de mentira) y el de
/// argonfix_directorio (BD FFI sin isolate + espejo
/// sembrado) para el Directorio.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/cliente_banco.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/centro_control.dart';
import 'package:ironbody_gym/ui/home.dart';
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
    // 2100-01-01 UTC: la sesión de mentira nunca caduca
    // durante el test, corra cuando corra.
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesion({
  required String email,
  required int telegramId,
  required String nombre,
}) async {
  final sesion = jsonEncode({
    'access_token': _jwtDeMentira(email),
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

/// Descarte determinista de los diálogos de apertura de
/// Home (permisos / novedades), igual que en
/// home_a_entregar_127.
Future<void> _descartarDialogos(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    if (find.byType(AlertDialog).evaluate().isEmpty) break;
    Navigator.of(tester.element(find.byType(HomeScreen)))
        .popUntil((r) => r.isFirst);
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Future<void> _abrirHome(WidgetTester tester) async {
  tester.view.physicalSize = const Size(960, 1280);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
  await _avanzarTiempo(tester);
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(seconds: 2));
  });
  await tester.pump(const Duration(milliseconds: 300));
  await _descartarDialogos(tester);
}

/// Preparación del Directorio (arnés de
/// argonfix_directorio): BD FFI sin isolate, espejo con
/// padrón MIXTO (dos de prueba y uno real) y la sesión
/// pedida ya fijada.
Future<void> _prepararDirectorio(
  WidgetTester tester, {
  required String email,
  required int telegramId,
  required String nombre,
}) async {
  const canalEventos = EventChannel('com.llfbandit.app_links/events');
  const canalMensajes = MethodChannel('com.llfbandit.app_links/messages');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockStreamHandler(
          canalEventos, MockStreamHandler.inline(onListen: (_, __) {}));
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(canalMensajes, (_) async => null);
  await tester.runAsync(() async {
    databaseFactory = databaseFactoryFfiNoIsolate;
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    await _fijarSesion(
        email: email, telegramId: telegramId, nombre: nombre);
    await LocalDb.instance.upsertMirror('clientes', 501, {
      'id': 501,
      'nombre': 'Prueba Banco Uno',
      'telefono': '51000001',
      'pagado_hasta': '2027-01-01',
      'estado': 'activo',
      'activo': 1,
    }, 1);
    await LocalDb.instance.upsertMirror('clientes', 502, {
      'id': 502,
      'nombre': 'Cliente Real Uno',
      'telefono': '58190002',
      'pagado_hasta': '2027-01-01',
      'estado': 'activo',
      'activo': 1,
    }, 1);
    await LocalDb.instance.upsertMirror('clientes', 503, {
      'id': 503,
      'nombre': 'Prueba Banco Dos',
      'telefono': '51000003',
      'pagado_hasta': '2027-01-01',
      'estado': 'activo',
      'activo': 1,
    }, 1);
  });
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

  group('G-G-02 · predicados puros', () {
    test('esTelegramBanco: solo −1003', () {
      expect(AuthService.esTelegramBanco(-1003), isTrue);
      expect(AuthService.esTelegramBanco(735772141), isFalse,
          reason: 'el dueño no es el banco');
      expect(AuthService.esTelegramBanco(969869611), isFalse,
          reason: 'Duany no es el banco');
      expect(AuthService.esTelegramBanco(0), isFalse);
      expect(AuthService.esTelegramBanco(null), isFalse);
    });

    test('esNombreClienteBanco: prefijo «prueba banco» '
        'normalizado', () {
      expect(esNombreClienteBanco('Prueba Banco Uno'), isTrue);
      expect(esNombreClienteBanco('prueba banco'), isTrue);
      expect(esNombreClienteBanco('  PRUEBA BANCO Dos  '), isTrue);
      expect(esNombreClienteBanco('PruebaBanco'), isFalse,
          reason: 'el prefijo lleva el espacio');
      expect(esNombreClienteBanco('Banco de Pruebas'), isFalse,
          reason: 'la frase al final no es el prefijo del '
              'protocolo');
      expect(esNombreClienteBanco('Laura Prueba Banco'), isFalse,
          reason: 'contener la frase no basta: debe EMPEZAR '
              'por ella');
      expect(esNombreClienteBanco('Cliente Real Uno'), isFalse);
      expect(esNombreClienteBanco(''), isFalse);
    });

    test('padronOfrecibleBanco: sin sesión banco la lista '
        'pasa intacta; con ella solo los de prueba', () {
      final mixto = <Map<String, dynamic>>[
        {'id': 1, 'nombre': 'Prueba Banco Uno'},
        {'id': 2, 'nombre': 'Cliente Real Uno'},
        {'id': 3, 'nombre': 'Prueba Banco Dos'},
        {'id': 4, 'nombre': 'Otra Real'},
      ];
      final intacta = padronOfrecibleBanco(mixto, sesionBanco: false);
      expect(identical(intacta, mixto), isTrue,
          reason: 'sin sesión banco ni se copia: byte a '
              'byte como hoy para Duany/Gabriel/Jc');
      final recortada = padronOfrecibleBanco(mixto, sesionBanco: true);
      expect(recortada.map((c) => c['id']).toList(), [1, 3]);
      expect(padronOfrecibleBanco(const [], sesionBanco: true),
          isEmpty);
    });
  });

  testWidgets('G-G-02 · esSesionBanco: sin sesión false; '
      'basta UNA señal (telegram −1003 o login '
      '«pruebabanco»); entrenador y dueño, false',
      (tester) async {
    // Sin sesión (este test corre antes de que el archivo
    // fije ninguna): ninguna señal, no es el banco.
    expect(AuthService().esSesionBanco, isFalse);

    await tester.runAsync(() => _fijarSesion(
        email: 'otro@ironbody.gym',
        telegramId: -1003,
        nombre: 'Sin Nombre Banco'));
    expect(AuthService().esSesionBanco, isTrue,
        reason: 'el telegram −1003 solo ya es el banco');

    await tester.runAsync(() => _fijarSesion(
        email: 'pruebabanco@ironbody.gym',
        telegramId: 111,
        nombre: 'Prueba Banco'));
    expect(AuthService().esSesionBanco, isTrue,
        reason: 'el login «pruebabanco» solo ya es el banco');

    await tester.runAsync(() => _fijarSesion(
        email: 'duany@ironbody.gym',
        telegramId: 969869611,
        nombre: 'Duany'));
    expect(AuthService().esSesionBanco, isFalse,
        reason: 'un entrenador real no es el banco');

    await tester.runAsync(() => _fijarSesion(
        email: 'jctr0602@ironbody.gym',
        telegramId: 735772141,
        nombre: 'Jc'));
    expect(AuthService().esSesionBanco, isFalse,
        reason: 'el dueño no es el banco');
  });

  group('G-G-04 · CentroControlScreen se autoprotege', () {
    testWidgets('sin dueño: aviso y sin pestañas',
        (tester) async {
      await tester.runAsync(() => _fijarSesion(
          email: 'duany@ironbody.gym',
          telegramId: 969869611,
          nombre: 'Duany'));
      await tester.pumpWidget(
          const MaterialApp(home: CentroControlScreen()));
      await tester.pump();
      expect(find.text('Solo el dueño ve el centro de control.'),
          findsOneWidget);
      expect(find.byType(TabBar), findsNothing,
          reason: 'el contenedor de dueño no se monta');
      expect(tester.takeException(), isNull);
    });

    testWidgets('con dueño: las 4 pestañas de siempre',
        (tester) async {
      await tester.runAsync(() => _fijarSesion(
          email: 'jctr0602@ironbody.gym',
          telegramId: 735772141,
          nombre: 'Jc'));
      await tester.pumpWidget(
          const MaterialApp(home: CentroControlScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Solo el dueño ve el centro de control.'),
          findsNothing);
      expect(find.byType(TabBar), findsOneWidget);
      for (final t in [
        'Qué pasó',
        'Registro',
        'Por persona',
        'Anomalías'
      ]) {
        expect(find.text(t), findsOneWidget, reason: 'pestaña $t');
      }
      // Desmontar y drenar temporizadores de las pestañas
      // embebidas antes de cerrar (contrato del arnés).
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 400));
    });
  });

  group('G-G-02 · Directorio con padrón mixto', () {
    testWidgets('con sesión del banco solo se ofrecen '
        'los «Prueba Banco …»', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _prepararDirectorio(tester,
          email: 'pruebabanco@ironbody.gym',
          telegramId: -1003,
          nombre: 'Prueba Banco');
      await tester.pumpWidget(
          const MaterialApp(home: BuscarScreen()));
      await tester.pumpAndSettle();
      expect(find.text('Prueba Banco Uno'), findsOneWidget);
      expect(find.text('Prueba Banco Dos'), findsOneWidget);
      expect(find.text('Cliente Real Uno'), findsNothing,
          reason: 'el cliente real ni entra en la foto '
              'ofrecida a la sesión del banco');
      expect(tester.takeException(), isNull);
    });

    testWidgets('con sesión de entrenador el padrón se '
        'ofrece entero', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _prepararDirectorio(tester,
          email: 'duany@ironbody.gym',
          telegramId: 969869611,
          nombre: 'Duany');
      await tester.pumpWidget(
          const MaterialApp(home: BuscarScreen()));
      await tester.pumpAndSettle();
      expect(find.text('Prueba Banco Uno'), findsOneWidget);
      expect(find.text('Prueba Banco Dos'), findsOneWidget);
      expect(find.text('Cliente Real Uno'), findsOneWidget,
          reason: 'para una sesión real nada cambia');
      expect(tester.takeException(), isNull);
    });
  });

  group('G-G-02 · la franja en la principal', () {
    testWidgets('con sesión del banco la franja '
        '«CUENTA DE PRUEBA» va fija sobre el contenido',
        (tester) async {
      databaseFactory = databaseFactoryFfi;
      await tester.runAsync(() => _fijarSesion(
          email: 'pruebabanco@ironbody.gym',
          telegramId: -1003,
          nombre: 'Prueba Banco'));
      await _abrirHome(tester);
      expect(find.byKey(const ValueKey('franja-cuenta-prueba')),
          findsOneWidget);
      expect(find.textContaining('CUENTA DE PRUEBA'),
          findsOneWidget);
      // Drenaje del arnés de la Home (como en
      // home_a_entregar_127): que ningún future FFI ni
      // temporizador de la pantalla quede vivo al cerrar.
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(seconds: 2));
      });
      await tester.pump(const Duration(milliseconds: 300));
      await _avanzarTiempo(tester);
    });

    testWidgets('con sesión de entrenador no hay franja '
        '(ni se construye)', (tester) async {
      databaseFactory = databaseFactoryFfi;
      await tester.runAsync(() => _fijarSesion(
          email: 'duany@ironbody.gym',
          telegramId: 969869611,
          nombre: 'Duany'));
      await _abrirHome(tester);
      expect(find.byKey(const ValueKey('franja-cuenta-prueba')),
          findsNothing);
      expect(find.textContaining('CUENTA DE PRUEBA'),
          findsNothing);
      // Drenaje del arnés de la Home (como en
      // home_a_entregar_127): que ningún future FFI ni
      // temporizador de la pantalla quede vivo al cerrar.
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(seconds: 2));
      });
      await tester.pump(const Duration(milliseconds: 300));
      await _avanzarTiempo(tester);
    });
  });
}
