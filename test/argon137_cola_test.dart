/// 1.38 · ARGON-137 (cola) — B2.
///
/// B2 (BAJA): volver de DetalleIncidenciaScreen no
/// recargaba ColaScreen: la fila de la incidencia quedaba
/// obsoleta (resuelta o reintentada en el detalle, la
/// lista seguía enseñando el estado viejo). Ahora ambos
/// caminos (botón «Abrir» y toque en la fila) esperan el
/// pop y recargan.
///
/// B1 (el héroe «Todo al día» con la tarjeta de Fotos en
/// «Sin verificar») no lleva test propio: su disparador
/// es un fallo de la consulta de protegidos a la BD, sin
/// costura de inyección en los tests; la rama nueva del
/// héroe se verifica por inspección y por la regresión
/// del área.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/cola.dart';
import 'package:ironbody_gym/ui/incidencias/detalle_incidencia.dart';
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

Future<void> _sesionDueno(WidgetTester tester) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso('jc@ironbody.local', 735772141),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e6',
      'aud': 'authenticated',
      'email': 'jc@ironbody.local',
      'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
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
      await File(p.join(dir, 'test_argon137_cola.db$suf')).delete();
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final font = File('assets/fonts/Roboto-Regular.ttf');
    if (await font.exists()) {
      final bytes = await font.readAsBytes();
      final loader = FontLoader('Roboto')
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = 'test_argon137_cola.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('argon137_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (_, __) {}));
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await _bdVacia();
  });

  testWidgets(
      'B2 · al volver del detalle, la lista recarga: la '
      'incidencia resuelta ya no se enseña', (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      final db = await LocalDb.instance.db;
      await db.insert('incidencias_local', {
        'id': 'inc-b2',
        'tipo': 'sync',
        'descripcion': 'Fuga en el baño',
        'estado': 'pendiente',
        'creada_por': 'Jc',
        'creada_en': '2026-11-18T09:00:00.000-04:00',
        'sync_estado': 'error',
        'sync_error': 'sin conexión al subir',
      });
    });
    await _sesionDueno(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    // La carga de la pantalla es asíncrona REAL (BD FFI):
    // hasta que no aterriza, la sección «Qué falló» no
    // existe y cualquier scroll revienta con «No element»
    // (los arrastres solo bombean tiempo falso). La señal
    // de «carga aterrizada» es el héroe «Atención
    // requerida» — el patrón probado de async04 —, no la
    // mera existencia de un Scrollable (que aparece ya en
    // el estado de carga y engañó al intento anterior).
    var cargo = false;
    for (var i = 0; i < 40 && !cargo; i++) {
      await _pumps(tester, 2);
      cargo = find.text('Atención requerida').evaluate().isNotEmpty;
    }
    expect(cargo, isTrue,
        reason: 'con una incidencia en error, el héroe debe '
            'pasar a «Atención requerida» al cargar');
    await tester.scrollUntilVisible(find.text('Qué falló'), 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);
    expect(find.text('Fuga en el baño'), findsOneWidget);
    await tester.ensureVisible(find.text('Fuga en el baño'));
    await _pumps(tester, 2);

    // Abrir el detalle por el botón de la fila.
    await tester.tap(find.text('Abrir').first);
    await _pumps(tester, 6);
    expect(find.byType(DetalleIncidenciaScreen), findsOneWidget);

    // Mientras tanto, la incidencia se resuelve (su fila
    // deja de estar en error en la BD).
    await tester.runAsync(() async {
      final db = await LocalDb.instance.db;
      await db.update('incidencias_local', {'sync_estado': 'synced'},
          where: 'id = ?', whereArgs: ['inc-b2']);
    });

    // Volver: la lista recarga — asíncrono real, como la
    // carga inicial — y la fila desaparece al asentarse la
    // recarga (esperarla con bombeos fijos se quedaba corta:
    // la fila vieja seguía pintada al assertar).
    await tester.pageBack();
    await _pumps(tester);
    expect(find.byType(DetalleIncidenciaScreen), findsNothing);
    var filaFuera = false;
    for (var i = 0; i < 40 && !filaFuera; i++) {
      await _pumps(tester, 2);
      filaFuera = find.text('Fuga en el baño').evaluate().isEmpty;
    }
    expect(filaFuera, isTrue,
        reason: 'B2: sin recarga al volver, la fila '
            'obsoleta seguiría pintada');
    // Cierre limpio como en async04: vaciar el árbol y
    // bombear para que el temporizador de fondo de la
    // pantalla (la bajada) se consuma antes de la
    // verificación de invariantes del arnés.
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
    // Las transacciones sqflite dejan temporizadores
    // internos de 10 s en la zona de tiempo falso, y la
    // recarga de vuelta (lo que B2 ejercita) corre al
    // final del test y los deja recién creados: se avanza
    // el reloj falso más allá de su vencimiento para que
    // la verificación de invariantes no los cace vivos.
    await tester.pump(const Duration(seconds: 11));
  });
}
