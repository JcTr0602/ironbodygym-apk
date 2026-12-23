/// 1.37 · Y2 Correcciones — D-03 (BAJA, Cluster D / C-6).
///
/// Si la consulta de protegidos del no-dueño CAE (el
/// fail-closed de 137-17: `protegidos == null` → ninguna
/// foto se enseña), la pastilla de la tarjeta «Fotos» de
/// la Cola pintaba «Al día» aunque el entrenador tuviera
/// fotos pendientes o en error: un verde falso sin señal
/// ni salida. Contrato que fija este test:
/// - con el filtro caído, la pastilla pinta el neutro
///   nombrado «Sin verificar» (el patrón de la casa para
///   lo no leído, ver salud_sync) y NO «Al día»;
/// - tocar la tarjeta reintenta la carga: cuando la
///   consulta vuelve, la pastilla dice la verdad (la foto
///   pendiente aparece contada).
///
/// El fallo se fuerza renombrando la tabla espejo
/// `clientes` en la BD de test: `mirrorPorIds('clientes')`
/// lanza, que es exactamente el disparador del catch de
/// `_cargar`. El ocultamiento fail-closed no se toca:
/// mientras el filtro está caído la foto NO se enseña.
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
      await File(p.join(dir, 'test_yunque137_d03.db$suf')).delete();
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
    // 1.40 (ADJ-TIPO-01/02, integración): la Barlow real,
    // como en el arnés de jornada y los 11 archivos que la
    // rama ya migró — este cargador propio quedó fuera de
    // aquella oleada y, con el cuerpo de la app en Barlow
    // sin cargar, medía con el glifo de reserva y fabricaba
    // un desborde fantasma de 32 px en la tarjeta «Fotos».
    final loaderBarlow = FontLoader('Barlow');
    for (final f in [
      'Barlow-Regular.ttf',
      'Barlow-Italic.ttf',
      'Barlow-Medium.ttf',
      'Barlow-SemiBold.ttf',
      'Barlow-Bold.ttf',
      'Barlow-ExtraBold.ttf'
    ]) {
      final bytes = await File('assets/fonts/$f').readAsBytes();
      loaderBarlow
          .addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loaderBarlow.load();
    // 1.50 (corr-cierre): la familia viva de los estilos
    // AppTexto es Manrope desde B5a-11; sin cargarla, el
    // texto cae a la fuente de reserva del host (glifos
    // anchos) y las filas desbordan en falso — el mismo
    // arreglo que P150-C aplicó a diseno_134_capturas y
    // este cierre a lote135_sl7 (G06-8c).
    final loaderManrope = FontLoader('Manrope');
    for (final f in [
      'Manrope-Regular.ttf',
      'Manrope-Medium.ttf',
      'Manrope-SemiBold.ttf',
      'Manrope-Bold.ttf',
      'Manrope-ExtraBold.ttf',
    ]) {
      final bytes = await File('assets/fonts/$f').readAsBytes();
      loaderManrope.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loaderManrope.load();
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = 'test_yunque137_d03.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('d03_docs');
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
      'filtro de protegidos caído: la pastilla dice «Sin '
      'verificar», no «Al día», y tocarla reintenta la carga',
      (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      final db = await LocalDb.instance.db;
      // Una foto pendiente DEL ENTRENADOR (su sello) de un
      // cliente cualquiera: pasa el filtro de autor y llega
      // a la consulta de protegidos.
      await db.insert('fotos_cola', {
        'op_uuid': 'foto-d03',
        'tipo': 'display',
        'cliente_id': 7,
        'suplemento_id': null,
        'ruta_local': '/no/existe/foto-d03.jpg',
        'estado': 'pendiente',
        'intentos': 0,
        'telegram_id': 999,
        'creado_en': '2026-11-18T09:00:00.000-04:00',
        'actualizado_en': '2026-11-18T09:00:00.000-04:00',
      });
      // El disparador: la lectura del espejo de clientes
      // lanza (tabla renombrada en la BD de test).
      await db.execute(
          'ALTER TABLE clientes RENAME TO clientes_rota_d03');
    });
    await _sesionEntrenador(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);

    await tester.scrollUntilVisible(find.text('Fotos'), 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);

    expect(find.text('Sin verificar'), findsOneWidget,
        reason: 'con el filtro caído el estado de las fotos '
            'es no-leído: neutro nombrado, nunca un verde');
    expect(find.text('Al día'), findsNothing,
        reason: '«Al día» con una foto pendiente sin poder '
            'comprobarla es el verde falso de D-03');

    // Reintento desde la propia tarjeta: la consulta
    // vuelve (tabla restaurada) y la pastilla dice la
    // verdad — la foto pendiente se cuenta.
    await tester.runAsync(() async {
      final db = await LocalDb.instance.db;
      await db.execute(
          'ALTER TABLE clientes_rota_d03 RENAME TO clientes');
    });
    await tester.tap(find.text('Sin verificar'));
    await _pumps(tester);
    expect(find.text('Sin verificar'), findsNothing,
        reason: 'tras el reintento el estado ya se pudo leer');
    // 1.54 Diferencial (a) P-05: la pastilla sin ceros
    // dice «1 por subir».
    expect(find.textContaining('1 por subir'), findsOneWidget,
        reason: 'la foto del entrenador aparece contada');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });
}
