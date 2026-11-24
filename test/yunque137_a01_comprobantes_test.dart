/// 1.37 · Y2 Correcciones — A-01 (MEDIA, Cluster A / C-2).
///
/// El comprobante en error cuyo archivo ya no está en el
/// teléfono era un callejón sin salida: la fila de «Qué
/// falló» solo ofrecía «Reintentar» y
/// `reactivarComprobantesError` salta los de archivo
/// ausente, así que contaba en el héroe y en la sección
/// PARA SIEMPRE (el callejón que ASYNC-05 cerró para las
/// fotos de incidencia). Contrato que fija este test,
/// usando solo la superficie previa (BD +
/// `comprobantesEnError` + la pantalla):
/// - `comprobantesEnError` marca cada fila con
///   `recuperable` (true si el archivo sigue en el
///   teléfono), como `fotosIncidenciasEnError`;
/// - la fila no recuperable ofrece «Descartar» con
///   confirmación (no «Reintentar»); descartarla borra la
///   fila: sale del conteo y no reaparece al recargar;
/// - la fila recuperable sigue ofreciendo «Reintentar»;
/// - si el reintento no marca ninguno (archivo ausente),
///   el snack NO suena a éxito ni anuncia «0 comprobantes
///   marcados»: dice que ninguno se pudo reintentar y por
///   qué, con significado de alerta.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/comprobantes.dart';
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
      await File(p.join(dir, 'test_yunque137_a01.db$suf')).delete();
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

Future<void> _insertarComprobante(String uuid, String ruta,
    {String estado = 'error'}) async {
  final db = await LocalDb.instance.db;
  await db.insert('comprobantes_pago', {
    'comprobante_uuid': uuid,
    'ruta_local': ruta,
    'estado': estado,
    'creado_en': '2026-11-18T10:00:00.000-04:00',
    'intentos': 5,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory docs;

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
    LocalDb.nombreArchivoDbForzado = 'test_yunque137_a01.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    docs = await Directory.systemTemp.createTemp('a01_docs');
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

  test('comprobantesEnError marca recuperable según el archivo',
      () async {
    final vivo = File('${docs.path}/comp-vivo.jpg');
    await vivo.writeAsBytes([1, 2, 3]);
    await _insertarComprobante('comp-perdido', '/no/existe/comp.jpg');
    await _insertarComprobante('comp-vivo', vivo.path);
    await _insertarComprobante('comp-pendiente', '/no/existe/otro.jpg',
        estado: 'pendiente');

    final filas =
        await ComprobantesService.instance.comprobantesEnError();
    expect(filas, hasLength(2),
        reason: 'solo los en error, no el pendiente');
    final porUuid = {
      for (final f in filas) '${f['comprobante_uuid']}': f
    };
    expect(porUuid['comp-perdido']?['recuperable'], isFalse,
        reason: 'sin archivo no hay reintento posible: la '
            'fila debe saberlo para ofrecer descarte');
    expect(porUuid['comp-vivo']?['recuperable'], isTrue,
        reason: 'con archivo, el reintento tiene sentido');
  });

  testWidgets(
      'la fila sin archivo ofrece «Descartar» (no «Reintentar»); '
      'descartarla la saca del conteo y no reaparece',
      (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final vivo = File('${docs.path}/comp-vivo-w.jpg');
    await tester.runAsync(() async {
      await vivo.writeAsBytes([4, 5, 6]);
      await _insertarComprobante(
          'comp-perdido-w', '/no/existe/comp-perdido-w.jpg');
      await _insertarComprobante('comp-vivo-w', vivo.path);
    });
    await _sesionDueno(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);

    await tester.scrollUntilVisible(find.text('Qué falló'), 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);

    // Dos filas de comprobante: la recuperable con su
    // reintento y la perdida con su descarte.
    expect(find.text('Comprobante de transferencia'), findsNWidgets(2));
    expect(find.byTooltip('Reintentar'), findsOneWidget,
        reason: 'solo la recuperable ofrece reintento');
    expect(find.byTooltip('Descartar'), findsOneWidget,
        reason: 'la no recuperable ofrece la salida terminal');

    // El descarte pide confirmación…
    await tester.tap(find.byTooltip('Descartar'));
    await _pumps(tester, 6);
    expect(find.text('Descartar comprobante'), findsOneWidget);
    await tester.tap(find.text('Sí, descartar'));
    await _pumps(tester);

    // …y confirmado, la fila sale de la BD y de la cuenta:
    // ya no está en error ni vuelve al recargar la pantalla.
    final enError = await tester.runAsync(
        () => ComprobantesService.instance.comprobantesEnError());
    expect(enError!.map((f) => '${f['comprobante_uuid']}'),
        ['comp-vivo-w'],
        reason: 'la descartada deja de contar; la viva queda');
    final db = await LocalDb.instance.db;
    final filas = await tester.runAsync(() => db.query(
        'comprobantes_pago',
        where: 'comprobante_uuid = ?',
        whereArgs: ['comp-perdido-w']));
    expect(filas, isEmpty,
        reason: 'borrado terminal de la fila local: no '
            'reaparece en la siguiente sesión');

    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);
    await tester.scrollUntilVisible(find.text('Qué falló'), 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);
    expect(find.text('Comprobante de transferencia'), findsOneWidget,
        reason: 'tras recargar solo queda la recuperable');
    expect(find.byTooltip('Descartar'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });

  testWidgets(
      'reintentar sin ningún archivo: el snack no suena a '
      'éxito ni anuncia «0 comprobantes marcados»',
      (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    // 1.39 (alineación GD-07, Argón GSYNC-PANTALLA): la
    // tarjeta de comprobantes en error del pliegue se
    // retiró por duplicar «Qué falló»; el reintento vive
    // ahora SOLO en la fila de «Qué falló» (el mismo
    // _reintentarComprobantes, que reverifica el archivo
    // al pulsar). La siembra se adapta a la superficie
    // nueva: el comprobante nace recuperable (archivo
    // real, su fila ofrece «Reintentar») y el archivo se
    // borra ANTES de pulsar — al pulsar no queda ninguno
    // reactivable y el aviso juzgado es el mismo de
    // A-01.
    final efimero = File('${docs.path}/comp-efimero-s.jpg');
    await tester.runAsync(() async {
      await efimero.writeAsBytes([4, 5, 6]);
      await _insertarComprobante('comp-efimero-s', efimero.path);
    });
    await _sesionDueno(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await _pumps(tester);

    await tester.scrollUntilVisible(find.text('Qué falló'), 120,
        scrollable: find.byType(Scrollable).first);
    await _pumps(tester, 4);
    await tester.runAsync(() async {
      await efimero.delete();
    });
    await tester.tap(find.byTooltip('Reintentar'));
    await _pumps(tester, 8);

    expect(find.text('0 comprobantes marcados para reintento'),
        findsNothing,
        reason: 'anunciar «0 marcados» como éxito es el '
            'agravante de A-01');
    expect(
        find.textContaining('Ningún comprobante se pudo '
            'reintentar'),
        findsOneWidget,
        reason: 'el aviso honesto nombra que no se marcó '
            'ninguno y por qué');
    await tester.pumpWidget(const SizedBox());
    await _pumps(tester, 4);
  });
}
