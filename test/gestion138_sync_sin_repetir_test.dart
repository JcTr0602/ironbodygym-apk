/// 1.38 (campo 2026-11-20, «Aquí se repite») — en el panel
/// «Resumen y detalle» de Sincronización, la CAUSA del último
/// ciclo se pintaba DOS veces: dentro de la tarjeta ámbar de
/// resumen («⚠️ Ojo: la sincronización no está al día. <la
/// causa entera, con su hora>») y otra vez, palabra por
/// palabra, en la banda roja de alerta de justo debajo.
/// La regla de la casa: el estado de sync y su causa se dicen
/// UNA sola vez. La corrección deja en el resumen solo el
/// ESTADO («Ojo: … no está al día») y la causa vive una sola
/// vez, en la banda de alerta del panel.
///
/// La siembra reproduce EXACTO el caso de la captura de Jc:
/// el motor persiste presupuesto_agotado con pierna «ciclo»
/// (sync.dart, corte P-9 de la 1.34) y la hora de pared de
/// La Habana en last_sync_error_ts.
///
/// 1.39 (alineación GD-03, Argón GSYNC-PANTALLA): la
/// banda de alerta SALIÓ del pliegue al primer nivel —
/// dentro era invisible con el pliegue cerrado — y solo
/// se pinta cuando el héroe no está ya diciendo ese
/// error como subtítulo. El invariante de esta batería
/// se conserva intacto (la causa se dice UNA sola vez
/// en toda la pantalla); lo que cambia es el DÓNDE se
/// cuenta: ya no se busca la causa como descendiente
/// del pliegue, sino en la pantalla entera, y se afirma
/// que dentro del pliegue ya no vive.
///
/// 1.48 (FIX-SUITE, adjudicación (a)): los conteos de
/// pantalla entera se hacen con skipOffstage: false. El
/// panel por desenlace de F3B-43 alargó la lista y, al
/// desplazar hasta el pliegue, el héroe (que es quien dice
/// la causa, una sola vez, como subtítulo) sale de la
/// ventana + caché del ListView: con el skipOffstage de
/// siempre el finder lo daba por ausente (0 apariciones)
/// aunque el árbol lo contiene exactamente una vez —
/// verificado contra el árbol de widgets. El invariante
/// (la causa se dice UNA vez en la pantalla) no cambia;
/// cambia el censo: se cuenta el árbol entero.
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
      await File(p.join(dir, 'test_138sync.db$suf')).delete();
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

/// El cuerpo plegado del panel «Resumen y detalle» (el Align
/// con la llave del SL-8): dentro viven la tarjeta de resumen
/// en sencillo y las bloqueadas. La de bajada y la banda de
/// alerta salieron al primer nivel en la 1.39 (GD-03). El
/// héroe y el control del pliegue quedan fuera.
Finder _panel() => find.byKey(const ValueKey('sl8-auxiliares'));

Finder _enPanel(String fragmento) => find.descendant(
    of: _panel(), matching: find.textContaining(fragmento));

/// 1.54 Diferencial (a) P-02: montaje SIN panel — el
/// pliegue «Resumen y detalle» y su tarjeta en sencillo se
/// retiraron; la causa vive una sola vez en la pantalla
/// (el subtítulo del héroe o la banda), y eso es lo que
/// estos casos cuentan, en la pantalla entera.
Future<void> _montarSinPanel(WidgetTester tester) async {
  tester.view.physicalSize = const Size(420, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await _sesionDueno(tester);
  await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
  await _pumps(tester);
  expect(find.text('Resumen y detalle'), findsNothing,
      reason: 'P-02: fuera el pliegue');
}

Future<void> _montarYAbrirPanel(WidgetTester tester) async {
  tester.view.physicalSize = const Size(420, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await _sesionDueno(tester);
  await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
  await _pumps(tester);
  await tester.scrollUntilVisible(find.text('Resumen y detalle'), 200,
      scrollable: find.byType(Scrollable).first);
  await _pumps(tester, 4);
  await tester.tap(find.text('Resumen y detalle'));
  await _pumps(tester, 6);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    // ARGON-138 P4-B1: la fuente real se carga SOLO si
    // los artefactos del SDK están donde esta máquina
    // los tiene; en otro entorno la batería corre igual
    // (las aserciones son de conteo de textos, no de
    // geometría) en vez de morir en el setUpAll por la
    // ruta absoluta.
    const dirFuentes =
        '/home/hatch/flutter-sdk/flutter/bin/cache/artifacts/material_fonts';
    if (await File('$dirFuentes/Roboto-Regular.ttf').exists()) {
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
    }
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = 'test_138sync.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('g138sync_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (_, __) {}));
  });

  // ARGON-138 P4-B1: el nombre de BD forzado es un
  // global compartido por toda la suite del repo: se
  // restaura al terminar, para que ningún otro archivo
  // herede la BD de esta batería.
  tearDownAll(() {
    LocalDb.nombreArchivoDbForzado = null;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await _bdVacia();
  });

  testWidgets(
      'con causa de presupuesto (la captura de Jc): la causa '
      'aparece UNA sola vez en la pantalla',
      (tester) async {
    // La siembra fiel del campo: código + pierna «ciclo» +
    // hora de pared 13:56, como lo persiste el motor.
    final db = LocalDb.instance;
    await db.setMeta('last_sync_error', 'presupuesto_agotado');
    await db.setMeta('last_sync_error_pierna', 'ciclo');
    await db.setMeta(
        'last_sync_error_ts', '2026-11-20T13:56:00.000');

    await _montarSinPanel(tester);

    // 1.54 Diferencial (a) P-02: la línea «Ojo:» vivía en
    // la tarjeta en sencillo del pliegue retirado: ya no
    // hay superficie que la pinte. El invariante se
    // conserva y se refuerza: la CAUSA se cuenta en la
    // pantalla entera y aparece una sola vez (en el
    // subtítulo del héroe, con esta siembra).
    expect(find.textContaining('Ojo:', skipOffstage: false),
        findsNothing,
        reason: 'sin pliegue no hay línea «Ojo:» que repita');
    expect(find.textContaining('se detuvo al agotar su presupuesto',
            skipOffstage: false),
        findsOneWidget,
        reason: 'la causa se dice una sola vez en la pantalla');
    expect(find.textContaining('· 13:56', skipOffstage: false), findsOneWidget,
        reason: 'ni la hora de la causa se duplica');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });

  testWidgets(
      'con otra causa (sin conexión en la bajada): también '
      'una sola vez — la duplicidad no era solo del presupuesto',
      (tester) async {
    final db = LocalDb.instance;
    await db.setMeta('last_sync_error', 'sin_conexion');
    await db.setMeta('last_sync_error_pierna', 'bajada');
    await db.setMeta('last_sync_error_tablas', 'clientes,pagos');
    await db.setMeta(
        'last_sync_error_ts', '2026-11-20T13:56:00.000');

    await _montarSinPanel(tester);

    // 1.54 Diferencial (a) P-02: sin la línea «Ojo:» del
    // sencillo, la causa compuesta vive una sola vez en
    // la pantalla — en el subtítulo del héroe con esta
    // siembra.
    expect(find.textContaining('Ojo:', skipOffstage: false),
        findsNothing);
    expect(find.textContaining('no se pudo completar',
            skipOffstage: false),
        findsOneWidget,
        reason: 'la causa compuesta de la bajada se dice '
            'una sola vez en la pantalla');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });

  testWidgets(
      'sin causa: ninguna superficie del panel inventa una '
      'línea «Ojo:» ni una banda con causa', (tester) async {
    await _montarSinPanel(tester);

    // 1.54 Diferencial (a) P-02: el conteo ya no es «del
    // panel» (no hay panel): ninguna superficie de la
    // pantalla inventa una línea «Ojo:» ni una causa.
    expect(find.textContaining('Ojo:', skipOffstage: false),
        findsNothing,
        reason: 'sin error vigente no hay línea «Ojo:»');
    expect(find.textContaining('no se pudo completar',
            skipOffstage: false),
        findsNothing);
    expect(find.textContaining('se detuvo al agotar su presupuesto',
            skipOffstage: false),
        findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });

  // ARGON-138 P4-B1 (el 4.º caso sugerido): con
  // operaciones por subir Y error vigente, la causa
  // también se dice una sola vez — la tarjeta de
  // resumen con pendientes no pinta línea «Ojo:» y la
  // causa vive solo en la banda de alerta.
  testWidgets(
      'con pendientes y error vigente: la causa aparece '
      'una sola vez en la pantalla', (tester) async {
    final db = LocalDb.instance;
    await db.setMeta('last_sync_error', 'presupuesto_agotado');
    await db.setMeta('last_sync_error_pierna', 'ciclo');
    await db.setMeta(
        'last_sync_error_ts', '2026-11-20T13:56:00.000');
    // Dos operaciones por subir en la cola real. El tipo
    // es uno REAL del catálogo (pago_mensual): con un tipo
    // inventado, describirTipoOp avisa «op_sin_etiquetar»
    // a la bitácora y su Timer de vaciado (3 s, reloj
    // falso) quedaba pendiente al cerrar el test — la
    // siembra fiel usa tipos que la app produce.
    final sq = await db.db;
    for (var i = 1; i <= 2; i++) {
      await sq.insert('ops_queue', {
        'op_uuid': 'op-138sync-$i',
        'tipo': 'pago_mensual',
        'payload': '{}',
        'estado': 'pendiente',
        'creada_ts': '2026-11-20T13:50:00.000',
      });
    }

    await _montarYAbrirPanel(tester);

    expect(_enPanel('Tienes 2 operaciones por subir'),
        findsOneWidget,
        reason: 'la tarjeta de resumen es la de '
            'pendientes, no la de subida limpia');
    expect(_enPanel('Ojo:'), findsNothing,
        reason: 'con pendientes, la tarjeta no pinta la '
            'línea de estado «Ojo:»');
    // 1.39 (GD-03): la causa, una sola vez en la
    // pantalla (el subtítulo del héroe con esta siembra)
    // y ninguna dentro del pliegue.
    expect(find.textContaining('se detuvo al agotar su presupuesto',
            skipOffstage: false),
        findsOneWidget,
        reason: 'la causa, una sola vez en la pantalla');
    expect(_enPanel('se detuvo al agotar su presupuesto'),
        findsNothing,
        reason: 'la causa ya no vive dentro del pliegue (GD-03)');
    expect(find.textContaining('· 13:56', skipOffstage: false), findsOneWidget,
        reason: 'ni la hora se duplica con pendientes');
    expect(_enPanel('· 13:56'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });
}
