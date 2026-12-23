/// Cura vista sync (incidente 2026-12-21) — la pantalla de
/// Sincronización (ColaScreen) escondía ops vivas:
///
/// (b) lo pendiente no tenía sección propia: las ops
/// pendientes solo existían mezcladas en «Operaciones
/// recientes» (ventana de 30) y la tarjeta de fotos era
/// el ÚLTIMO bloque del scroll. Ahora hay una sección
/// «Por subir» fija tras el héroe, leída de la BD SIN
/// truncar (LocalDb.opsPorSubir), con las fotos
/// pendientes integradas en ella.
///
/// (a) una op viva podía ser invisible en su propio
/// teléfono: la ventana de 30 la expulsaba, o la autoría
/// fail-closed la ocultaba al no-dueño por ser de otro
/// actor. Ahora la ventana no expulsa no terminales y
/// las de otro actor se AGRUPAN rotuladas («De otro
/// actor en este teléfono») en vez de ocultarse.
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

Future<void> _sesion(WidgetTester tester,
    {required String email,
    required int telegramId,
    Map<String, dynamic> userMetadata = const {}}) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso(email, telegramId),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e9',
      'aud': 'authenticated',
      'email': email,
      'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
      'user_metadata': userMetadata,
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await tester.runAsync(() async {
    await Supabase.instance.client.auth.setInitialSession(sesion);
  });
}

Future<void> _sesionDueno(WidgetTester tester) =>
    _sesion(tester, email: 'jc@ironbody.local', telegramId: 735772141);

Future<void> _sesionEntrenador(WidgetTester tester) => _sesion(tester,
    email: 'duany@ironbody.local',
    telegramId: 999,
    userMetadata: {'nombre': 'Duany'});

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_cura_vista_sync.db$suf')).delete();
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

Future<void> _op({
  required String uuid,
  required String estado,
  String tipo = 'pago_mensual',
  required String ts,
  int? telegramId,
  Map<String, dynamic> payload = const {'cliente_id': 7},
}) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': tipo,
    'payload': jsonEncode(payload),
    'estado': estado,
    'creada_ts': ts,
    if (telegramId != null) 'telegram_id': telegramId,
  });
}

String _ts(int hora, int minuto) =>
    '2026-12-21T${hora.toString().padLeft(2, '0')}:'
    '${minuto.toString().padLeft(2, '0')}:00.000-04:00';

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
    LocalDb.nombreArchivoDbForzado = 'test_cura_vista_sync.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('cura_vista_docs');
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

  test(
      'opsPorSubir: TODAS las no terminales sin ventana, '
      'fuera las terminales', () async {
    // 5 pendientes antiguas y el resto de vivas.
    for (var i = 0; i < 5; i++) {
      await _op(uuid: 'pend-$i', estado: 'pendiente', ts: _ts(7, i));
    }
    await _op(uuid: 'env-0', estado: 'enviada', ts: _ts(7, 10));
    await _op(uuid: 'env-1', estado: 'enviada', ts: _ts(7, 11));
    await _op(uuid: 'err-0', estado: 'error', ts: _ts(7, 12));
    // Terminales / decididas: no son «por subir».
    await _op(uuid: 'rev-0', estado: 'necesita_revision', ts: _ts(7, 13));
    await _op(uuid: 'rech-0', estado: 'rechazada', ts: _ts(7, 14));
    // 35 aplicadas recientes: empujan a las pendientes
    // fuera de la ventana de 30 de recentOps.
    for (var i = 0; i < 35; i++) {
      await _op(uuid: 'apl-$i', estado: 'aplicada', ts: _ts(10, i));
    }
    // La ventana, como antes: las pendientes no caben.
    final ventana = await LocalDb.instance.recentOps();
    expect(ventana, hasLength(30));
    expect(ventana.any((o) => o['op_uuid'] == 'pend-0'), isFalse,
        reason: 'la ventana de 30 sí expulsa a la pendiente antigua');

    final porSubir = await LocalDb.instance.opsPorSubir();
    expect(porSubir, hasLength(8),
        reason: '5 pendientes + 2 enviadas + 1 error, sin truncar');
    final uuids = porSubir.map((o) => '${o['op_uuid']}').toSet();
    expect(
        uuids,
        containsAll(
            ['pend-0', 'pend-4', 'env-0', 'env-1', 'err-0']));
    expect(uuids.any((u) => u.startsWith('apl-')), isFalse);
    expect(uuids.contains('rev-0'), isFalse);
    expect(uuids.contains('rech-0'), isFalse);
    // Orden de trabajo: la más antigua primero.
    expect(porSubir.first['op_uuid'], 'pend-0');
    expect(porSubir.last['op_uuid'], 'err-0');
  });

  testWidgets(
      '«Por subir» pinta las pendientes fuera de la ventana '
      'de 30 y recientes queda como historial', (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      for (var i = 0; i < 5; i++) {
        await _op(
            uuid: 'pend-$i',
            estado: 'pendiente',
            tipo: 'inscribir',
            ts: _ts(7, i));
      }
      for (var i = 0; i < 35; i++) {
        await _op(uuid: 'apl-$i', estado: 'aplicada', ts: _ts(10, i));
      }
    });
    await _sesionDueno(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);

    await tester.scrollUntilVisible(find.text('Por subir · 5'), 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);
    expect(find.text('Por subir · 5'), findsOneWidget,
        reason: 'la sección nombra las 5 vivas, sin truncar');
    expect(find.text('Inscripción'), findsNWidgets(5),
        reason: 'las 5 inscripciones pendientes tienen su fila '
            'aunque la ventana de recientes las expulsó');
    // 1.54 Diferencial (a) P-06: el historial de terminales
    // vive en la tarjeta plegada «Ya subidas · N» (fuera el
    // muro de recientes abierto): conserva su ventana de 30.
    expect(find.text('Ya subidas · 30'), findsOneWidget,
        reason: 'recientes conserva su ventana, ya como historial '
            'de terminales en «Ya subidas»');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });

  testWidgets(
      'las fotos pendientes viven DENTRO de «Por subir», '
      'antes del historial', (tester) async {
    // Superficie: la de la familia de fotos de la casa
    // (fase135 usa la de por defecto, 800×600). A 420 dp
    // la pantalla con una foto pendiente lanza HOY un
    // desbordamiento horizontal de 32 px en un flex de
    // 354×100 — PREEXISTENTE: se reproduce idéntico con
    // el código sin esta cura (HEAD) y estos mismos
    // datos; no lo introduce el movimiento de la tarjeta
    // y queda nombrado como residual en el informe de la
    // cura. La conducta de ESTE test (dónde vive la
    // tarjeta) no depende del ancho.
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await _op(uuid: 'apl-0', estado: 'aplicada', ts: _ts(10, 0));
      // La foto en su forma de producción: el trío
      // thumb/display/original de un cliente, con su
      // archivo real en disco.
      final archivo = await File(
              '${Directory.systemTemp.path}/cura_vista_foto.jpg')
          .create(recursive: true);
      await archivo.writeAsBytes([1, 2, 3]);
      final db = await LocalDb.instance.db;
      for (final tipo in ['thumb', 'display', 'original']) {
        await db.insert('fotos_cola', {
          'op_uuid': 'foto-pend-1',
          'tipo': tipo,
          'cliente_id': 7,
          'ruta_local': archivo.path,
          'estado': 'pendiente',
          'intentos': 0,
          'ultimo_error': null,
          'forzar_qos': 0,
          'creado_en': '2026-12-21T07:30:00.000-04:00',
          'actualizado_en': '2026-12-21T07:30:00.000-04:00',
        });
      }
    });
    await _sesionDueno(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);

    // 1.54 Diferencial (a) P-06: el historial se ancla en
    // «Ya subidas · 1» (la tarjeta plegada que sustituye a
    // «Operaciones recientes»).
    await tester.scrollUntilVisible(
        find.text('Ya subidas · 1'), 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);
    expect(find.text('Por subir · 1'), findsOneWidget,
        reason: 'la foto pendiente abre la sección aunque no '
            'haya ops por subir');
    expect(find.text('Fotos'), findsOneWidget,
        reason: 'la tarjeta de fotos existe, integrada');
    expect(
        tester.getTopLeft(find.text('Fotos')).dy,
        lessThan(
            tester.getTopLeft(find.text('Ya subidas · 1')).dy),
        reason: 'la tarjeta de fotos ya no va tras todo el '
            'historial: vive en «Por subir», antes de recientes');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });

  testWidgets(
      'la op de otro actor se ve AGRUPADA y rotulada, '
      'no oculta por la autoría fail-closed', (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      // La propia del entrenador (su telegram_id de sesión: 999).
      await _op(
          uuid: 'mia-pend',
          estado: 'pendiente',
          tipo: 'pago_mensual',
          ts: _ts(8, 0),
          telegramId: 999);
      // La de OTRO actor en el mismo teléfono (telegram_id 555):
      // con la autoría fail-closed no se le pintaba en
      // ningún sitio.
      await _op(
          uuid: 'ajena-pend',
          estado: 'pendiente',
          tipo: 'inscribir',
          ts: _ts(8, 5),
          telegramId: 555);
    });
    await _sesionEntrenador(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);

    await tester.scrollUntilVisible(find.text('Por subir · 2'), 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);
    expect(find.text('Por subir · 2'), findsOneWidget,
        reason: 'la sección cuenta las dos vivas del teléfono');
    expect(find.text('Pago mensual'), findsOneWidget,
        reason: 'su pago pendiente tiene fila propia');
    // 1.54 Diferencial (a) P-08: «actor» era jerga interna;
    // el grupo se rotula «De otro usuario en este teléfono».
    expect(find.text('De otro usuario en este teléfono · 1'),
        findsOneWidget,
        reason: 'el grupo rotulado existe');
    expect(find.text('Inscripción'), findsOneWidget,
        reason: 'la inscripción ajena se VE (antes la autoría '
            'fail-closed la ocultaba de lista y conteos)');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });
}
