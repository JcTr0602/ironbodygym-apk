/// YUNQUE 1.42 → 1.43 · B-07: al FALLAR la lectura de
/// reportes, `_actualizarConteoReportes` marcaba el conteo
/// como sin verificar (chip F6, correcto) pero conservaba
/// `_idsConReportePendiente`: las marcas «⭐ Reporte por
/// confirmar» de las filas seguían presentándose como
/// vigentes en la misma pantalla que declaraba la fuente
/// sin verificar. Al fallar, las marcas se RETIRAN.
///
/// Arnés: el de inv_lista_g142 (servidor HTTP falso +
/// servicio y costuras inyectados).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/plus_reportes.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/invitados.dart' as ui_inv;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final sufijo in ['', '-wal', '-shm']) {
    try {
      await File('${p.join(dir, 'ironbody.db')}$sufijo').delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<void> _drenar(WidgetTester tester,
    {int vueltas = 10, int ms = 60}) async {
  for (var i = 0; i < vueltas; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration(milliseconds: ms));
    });
    await tester.pump(const Duration(milliseconds: 60));
  }
}

String _jwtFalso(String email, String sub) {
  String b64(String s) => base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  return '${b64('{"alg":"HS256","typ":"JWT"}')}'
      '.${b64('{"exp":$exp,"sub":"$sub",'
          '"email":"$email","aud":"authenticated"}')}'
      '.firma';
}

class _HttpReal extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    HttpOverrides.global = null;
    try {
      return HttpClient(context: context);
    } finally {
      HttpOverrides.global = this;
    }
  }
}

Future<HttpServer> _servidorFake() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        final cuerpo = await utf8.decoder.bind(req).join();
        final datos = jsonDecode(cuerpo) as Map<String, dynamic>;
        final email = '${datos['email'] ?? ''}';
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({
          'access_token': _jwtFalso(email, 'uuid-dueno'),
          'token_type': 'bearer',
          'expires_in': 3600,
          'refresh_token': 'refresh-falso',
          'user': {
            'id': 'uuid-dueno',
            'email': email,
            'aud': 'authenticated',
            'app_metadata': {'telegram_id': 735772141},
            'user_metadata': {},
          },
        }));
      } else if (req.method == 'GET') {
        res.headers.contentType = ContentType.json;
        res.write('[]');
      } else {
        res.statusCode = 201;
        res.write('[]');
      }
    } finally {
      await res.close();
    }
  });
  return server;
}

InvitadosService _svc() => InvitadosService(
      rpc: (nombre, params) async {
        if (nombre == 'invitados_listar') {
          return {
            'invitados': [
              {
                'id': 'a',
                'nombre': 'Ana Torres',
                'telefono': '58112233',
                'estado': 'activo',
                'creado_en': '2026-11-20T10:00:00',
                'caduca_en': '2026-12-15T10:00:00',
                'dias_restantes': 24,
                'plus_activo': true,
                'plus_hasta': '2026-12-31T10:00:00',
                'plus_dias_restantes': 30,
                'plus_origen': 'pago',
              },
            ],
          };
        }
        if (nombre == 'invitados_resumen') {
          return {
            'total': 1,
            'solicitudes': 0,
            'nuevos': 1,
            'por_expirar': 0,
            'plus': 1,
            'plus_por_vencer': 0,
            'caducados': 0,
            'convertidos': 0,
          };
        }
        return null;
      },
    );

ReportePlus _reporte(String invitadoId) => ReportePlus(
      id: '7',
      invitadoId: invitadoId,
      nombre: 'Ana Torres',
      telefono: '58112233',
      monto: 1000,
      referencia: 'REF1',
      banco: 'BANDEC',
      movilOrigen: '58112233',
      creadoEn: DateTime(2026, 12, 1, 9),
    );

void main() {
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    HttpOverrides.global = _HttpReal();
    server = await _servidorFake();
    await Supabase.initialize(
      url: 'http://${server.address.host}:${server.port}',
      anonKey: 'anon-falsa',
    );
    final docs = await Directory.systemTemp.createTemp('b07_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (_, __) {}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.llfbandit.app_links/messages'),
            (call) async => null);
  });

  tearDownAll(() async {
    await server.close(force: true);
  });

  setUp(() async {
    await _bdVacia();
    ui_inv.servicioInvitadosParaTest = _svc();
    ui_inv.conteoReportesPlusParaTest = null;
    ui_inv.reportesPendientesParaTest = () async => [_reporte('a')];
  });

  tearDown(() {
    ui_inv.servicioInvitadosParaTest = null;
    ui_inv.conteoReportesPlusParaTest = null;
    ui_inv.reportesPendientesParaTest = null;
  });

  testWidgets('B-07: si la siguiente lectura de reportes '
      'falla, la marca de la fila se retira y la pantalla lo '
      'dice sin verificar', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.oscuro(),
      home: Scaffold(
          body: ui_inv.InvitadosScreen(
              key: UniqueKey(), embebido: true)),
    ));
    await _drenar(tester);
    await tester.pump(const Duration(milliseconds: 450));

    // Primera lectura buena: la fila nace marcada.
    expect(find.text('⭐ Reporte por confirmar'), findsOneWidget,
        reason: 'con la lectura buena, la marca vive');

    // La siguiente lectura FALLA; una recarga (cambio de
    // filtro) la dispara en segundo plano.
    ui_inv.reportesPendientesParaTest =
        () async => throw Exception('red caída (fake)');
    // 1.44 (Invitados V3): ya no hay chip «Nuevos · 1» — el
    // filtro vive en el botón de la cabecera («Todos (1)»)
    // y la hoja «Filtrar invitados», como en
    // g144_invitados_v3_cabecera_test. Cambiar el filtro
    // dispara la misma recarga en segundo plano.
    await tester.tap(find.text('Todos (1)'));
    await _drenar(tester, vueltas: 6);
    await tester.tap(find.text('Nuevos (1)'));
    await _drenar(tester, vueltas: 12);
    await tester.pump(const Duration(milliseconds: 450));

    expect(
        find.text('Reportes Plus: sin verificar · Reintentar'),
        findsOneWidget,
        reason: 'el chip F6 declara la fuente sin verificar');
    expect(find.text('⭐ Reporte por confirmar'), findsNothing,
        reason: 'la marca vieja no se presenta como vigente: '
            'se retira con el fallo');
    expect(tester.takeException(), isNull);
  });
}
