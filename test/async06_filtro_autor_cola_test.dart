/// 1.37 (ASYNC-06, SYNC-05d adjudicado) — `_compError` y
/// `_fotosIncError` se filtran por autor para el no-dueño.
///
/// El hueco: comprobantes y fotos de incidencias en error
/// se cargaban GLOBALES, sin la rama de autor que las ops
/// (esOpMia) y las fotos de la cola (fotoVisibleParaActor)
/// sí tienen: un entrenador veía en su héroe y en su
/// sección fallos de otros que no puede resolver y su
/// número no reconciliaba con «lo suyo».
/// - Fotos de incidencias: su sello es el creada_por de la
///   incidencia padre (lo trae fotosIncidenciasEnError).
/// - Comprobantes: su tabla no guarda sello alguno → lo no
///   acreditable es del dueño (la regla de las fotos sin
///   sello): el no-dueño no los ve ni los cuenta.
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
    'sub': '00000000-0000-0000-0000-0000000000e9',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _sesionEntrenador(WidgetTester tester) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso('duany@ironbody.local', 999),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e9',
      'aud': 'authenticated',
      'email': 'duany@ironbody.local',
      'app_metadata': {'telegram_id': 999, 'provider': 'email'},
      'user_metadata': {'nombre': 'Duany'},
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
      await File(p.join(dir, 'test_async06.db$suf')).delete();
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

Future<void> _incidenciaConFoto({
  required String incId,
  required String fotoId,
  required String creadaPor,
  required String descripcion,
}) async {
  final db = await LocalDb.instance.db;
  await db.insert('incidencias_local', {
    'id': incId,
    'tipo': 'sync',
    'descripcion': descripcion,
    'estado': 'pendiente',
    'creada_por': creadaPor,
    'creada_en': '2026-11-18T09:00:00.000-04:00',
    'sync_estado': 'synced',
  });
  await db.insert('incidencias_fotos', {
    'id': fotoId,
    'incidencia_id': incId,
    'local_path': '/no/existe/$fotoId.jpg',
    'sync_estado': 'error',
    'creado_en': '2026-11-18T09:01:00.000-04:00',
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
    LocalDb.nombreArchivoDbForzado = 'test_async06.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('async06_docs');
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

  group('predicados puros de autor', () {
    test('foto de incidencia: dueño todo; no-dueño solo su sello', () {
      expect(
          fotoIncidenciaVisibleParaActor({'creada_por': 'Jc'},
              esDueno: true, miActor: 'Duany'),
          isTrue);
      expect(
          fotoIncidenciaVisibleParaActor({'creada_por': 'Duany'},
              esDueno: false, miActor: 'Duany'),
          isTrue);
      expect(
          fotoIncidenciaVisibleParaActor({'creada_por': 'Jc'},
              esDueno: false, miActor: 'Duany'),
          isFalse);
      expect(
          fotoIncidenciaVisibleParaActor({'creada_por': null},
              esDueno: false, miActor: 'Duany'),
          isFalse,
          reason: 'sin sello no se acredita (fail-closed)');
      expect(
          fotoIncidenciaVisibleParaActor({'creada_por': 'Duany'},
              esDueno: false, miActor: null),
          isFalse,
          reason: 'sin nombre de sesión no se acredita');
    });

    test('comprobante: dueño todo; no-dueño solo su sello '
        '(1.53, D5-4 pieza 2)', () {
      expect(
          comprobanteVisibleParaActor({},
              esDueno: true, miActor: 'Duany'),
          isTrue);
      expect(
          comprobanteVisibleParaActor({'creado_por': 'Duany'},
              esDueno: false, miActor: 'Duany'),
          isTrue,
          reason: 'el entrenador SÍ ve su comprobante fallido');
      expect(
          comprobanteVisibleParaActor({'creado_por': 'Jc'},
              esDueno: false, miActor: 'Duany'),
          isFalse);
      expect(
          comprobanteVisibleParaActor({},
              esDueno: false, miActor: 'Duany'),
          isFalse,
          reason: 'sin sello (fila previa a la 1.53) no se '
              'acredita: solo la ve el dueño, como antes');
      expect(
          comprobanteVisibleParaActor({'creado_por': 'Duany'},
              esDueno: false, miActor: null),
          isFalse,
          reason: 'sin nombre de sesión no se acredita');
    });
  });

  test('fotosIncidenciasEnError trae el creada_por del padre', () async {
    await _incidenciaConFoto(
        incId: 'inc-duany',
        fotoId: 'foto-duany',
        creadaPor: 'Duany',
        descripcion: 'La suya');
    final filas = await LocalDb.instance.fotosIncidenciasEnError();
    expect(filas.single['creada_por'], 'Duany');
  });

  testWidgets(
      'el entrenador solo ve y cuenta SU foto de incidencia: '
      'ni la ajena ni el comprobante sin sello',
      (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await _incidenciaConFoto(
          incId: 'inc-duany-w',
          fotoId: 'foto-duany-w',
          creadaPor: 'Duany',
          descripcion: 'La suya');
      await _incidenciaConFoto(
          incId: 'inc-jc-w',
          fotoId: 'foto-jc-w',
          creadaPor: 'Jc',
          descripcion: 'La del dueño');
      final db = await LocalDb.instance.db;
      await db.insert('comprobantes_pago', {
        'comprobante_uuid': 'comp-sin-sello',
        'ruta_local': '/no/existe/comp.jpg',
        'estado': 'error',
        'creado_en': '2026-11-18T10:00:00.000-04:00',
      });
    });
    await _sesionEntrenador(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);

    // Sin filtrar serían 3 (2 fotos + 1 comprobante); con
    // el filtro de autor el héroe del entrenador dice 1.
    expect(find.text('1 elemento falló y necesita tu revisión'),
        findsOneWidget,
        reason: 'solo cuenta lo suyo');
    await tester.scrollUntilVisible(find.text('Qué falló'), 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);
    expect(find.text('Foto de incidencia'), findsOneWidget,
        reason: 'una sola fila de foto: la suya');
    expect(find.text('Comprobante de transferencia'), findsNothing,
        reason: 'el comprobante sin sello no se le nombra');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });
}
