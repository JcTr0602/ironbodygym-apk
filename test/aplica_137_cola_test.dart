/// 1.37 (137-31, CAMPO-G3) — la pantalla Sincronización:
/// el héroe suma CUATRO cubetas (ops, fotos, comprobantes,
/// fotos de incidencias) y la sección «Qué falló» nombra
/// cada elemento con su motivo y su acción, PRIMERO en la
/// pantalla. Aquí se fija la pierna de operaciones:
/// - LocalDb.opsFallidas devuelve las fallidas SIN la
///   ventana de 30 y sin las rechazadas ya reconocidas:
///   el mismo conjunto que el héroe cuenta.
/// - Con una rechazada por diseño (CAMPO-15), la sección
///   la enseña con su explicación de diseño y su acción
///   «Reconocer», antes de «Operaciones recientes», y al
///   reconocerla la sección desaparece.
///
/// Arnés: el de fase1_correcciones_cola (sesión de dueño
/// con JWT falso, BD ffi vacía por test).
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

const _msgCampo15 = 'el liquidado es el propio dueño: su '
    'efectivo no entra al pendiente a entregar y no se liquida';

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
      await File(p.join(dir, 'test_aplica137_cola.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<void> _op({
  required String uuid,
  required String estado,
  required String ts,
  String tipo = 'pago_mensual',
  String error = '',
}) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': tipo,
    'payload': jsonEncode({'cliente_id': 7}),
    'estado': estado,
    'error': error,
    'creada_ts': ts,
  });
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
    LocalDb.nombreArchivoDbForzado = 'test_aplica137_cola.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('a137_cola_docs');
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

  test('opsFallidas: sin ventana y sin las reconocidas; '
      'suma lo mismo que el héroe', () async {
    await _op(
        uuid: 'f-error',
        estado: 'error',
        ts: '2026-11-18T08:00:00.000-04:00',
        error: 'sin conexión');
    await _op(
        uuid: 'f-revision',
        estado: 'necesita_revision',
        ts: '2026-11-18T08:01:00.000-04:00');
    await _op(
        uuid: 'f-rechazada',
        estado: 'rechazada',
        ts: '2026-11-18T08:02:00.000-04:00',
        error: _msgCampo15);
    await _op(
        uuid: 'f-reconocida',
        estado: 'rechazada',
        ts: '2026-11-18T08:03:00.000-04:00',
        error: 'otro motivo del servidor');
    await _op(
        uuid: 'f-pendiente',
        estado: 'pendiente',
        ts: '2026-11-18T08:04:00.000-04:00');
    await _op(
        uuid: 'f-aplicada',
        estado: 'aplicada',
        ts: '2026-11-18T08:05:00.000-04:00');
    await _op(
        uuid: 'f-enviada',
        estado: 'enviada',
        ts: '2026-11-18T08:06:00.000-04:00');
    expect(
        await LocalDb.instance
            .marcarOpRechazadaReconocida('f-reconocida'),
        isTrue);

    final fallidas = await LocalDb.instance.opsFallidas();
    expect(fallidas.map((f) => '${f['op_uuid']}').toList(),
        ['f-error', 'f-revision', 'f-rechazada'],
        reason: 'las tres fallidas vivas, de más vieja a '
            'más nueva; ni la reconocida ni los estados '
            'que no son fallo');
    final heroe = await LocalDb.instance.conteosHeroeCola();
    expect(heroe.error, fallidas.length,
        reason: 'el número del héroe y la lista de la '
            'sección son el mismo conjunto');
  });

  testWidgets(
      'la rechazada por diseño (CAMPO-15) se nombra en '
      '«Qué falló» en su grupo de diseño (P-GES-14), con '
      'su explicación y su acción, sin contar en el héroe; '
      'reconocerla cierra la sección',
      (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await _op(
          uuid: 'liq-dueno',
          estado: 'rechazada',
          ts: '2026-11-16T21:00:00.000-04:00',
          tipo: 'liquidar_pendiente',
          error: _msgCampo15);
    });
    await _sesionDueno(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);

    // INTEGRACIÓN 1.48 R2 (contrato actualizado a lo
    // adjudicado en P-GES-14, LISTA.md): el héroe y «Qué
    // falló» SEPARAN los descartes por diseño (CAMPO-15)
    // de los fallos de subida — la rechazada por diseño
    // NO se suma a «necesitan tu revisión» ni pone el
    // héroe en «Atención requerida». El contrato 1.37
    // esperaba el héroe CON la rechazada dentro (1
    // elemento falló): manda P-GES-14. La sección sí sale
    // (solo por el grupo de diseño) y la fila se nombra
    // en su grupo, con su explicación y su «Reconocer»;
    // reconocerla sigue cerrando la sección.
    expect(find.text('Atención requerida'), findsNothing,
        reason: 'un descarte por diseño no es un fallo que '
            'necesite revisión (P-GES-14)');
    expect(find.textContaining('↓'), findsNothing);
    expect(find.textContaining('↑'), findsNothing);
    expect(find.text('1 elemento falló y necesita tu revisión'),
        findsNothing);

    await tester.scrollUntilVisible(find.text('Qué falló'), 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);

    expect(find.text('Qué falló'), findsOneWidget);
    expect(find.text('Descartadas por diseño (no son fallos)'),
        findsOneWidget,
        reason: 'el grupo propio de P-GES-14 dentro de '
            '«Qué falló»');
    // Primero: «Qué falló» va por encima de las recientes.
    expect(
        tester.getTopLeft(find.text('Qué falló')).dy,
        lessThan(
            tester.getTopLeft(find.text('Operaciones recientes')).dy));
    // El rechazo por diseño se explica como diseño, con
    // su acción propia (reconocer), no como un fallo más.
    expect(find.textContaining('No es un fallo'), findsWidgets);
    expect(find.text('Reconocer'), findsOneWidget);

    await tester.tap(find.text('Reconocer'));
    await _pumps(tester);
    for (var i = 0;
        i < 40 && find.text('Qué falló').evaluate().isNotEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(find.text('Qué falló'), findsNothing,
        reason: 'reconocida la única fallida, la sección '
            'sale: la fila en cero no aparece');
    // Drenar el temporizador del snack de «reconocida»
    // antes de que el arnés desmonte el árbol.
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 1));
  });
}
