/// YUNQUE 1.42 → 1.43 · E-03: la LISTA de invitados pintaba
/// el dorado Plus CRUDO de tema claro (0xFF9A7B0A) también
/// en tema oscuro; la tarjeta de Inicio ya usaba el par
/// declarado `doradoPlusDe` (oscuro 0xFFD4AF37). La línea
/// Plus de la fila («⭐ Plus hasta el … · origen: pago») es
/// un Text cuyo color sale de esa constante: en oscuro debe
/// resolver 0xFFD4AF37 y en claro 0xFF9A7B0A.
///
/// Arnés: el de inv_lista_g142 (servidor HTTP falso +
/// servicio inyectado por las costuras de la pantalla).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/localdb.dart';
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
    final docs = await Directory.systemTemp.createTemp('e03_docs');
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
    ui_inv.conteoReportesPlusParaTest = () async => 0;
    ui_inv.reportesPendientesParaTest = null;
  });

  tearDown(() {
    ui_inv.servicioInvitadosParaTest = null;
    ui_inv.conteoReportesPlusParaTest = null;
    ui_inv.reportesPendientesParaTest = null;
  });

  Future<void> montar(WidgetTester tester, ThemeData tema) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: tema,
      home: Scaffold(
          body: ui_inv.InvitadosScreen(
              key: UniqueKey(), embebido: true)),
    ));
    await _drenar(tester);
    await tester.pump(const Duration(milliseconds: 450));
  }

  testWidgets('E-03: en tema OSCURO la línea Plus pinta el '
      'dorado oscuro declarado (0xFFD4AF37)', (tester) async {
    await montar(tester, AppTema.oscuro());
    final finder =
        find.text('⭐ Plus hasta el 31/12/2026 · origen: pago');
    expect(finder, findsOneWidget);
    final texto = tester.widget<Text>(finder);
    expect(texto.style?.color, const Color(0xFFD4AF37),
        reason: 'en oscuro el dorado Plus es el par declarado, '
            'no el crudo de claro');
    expect(tester.takeException(), isNull);
  });

  testWidgets('E-03: en tema CLARO la línea Plus conserva el '
      'dorado de claro (0xFF9A7B0A)', (tester) async {
    await montar(tester, AppTema.claro());
    final finder =
        find.text('⭐ Plus hasta el 31/12/2026 · origen: pago');
    expect(finder, findsOneWidget);
    final texto = tester.widget<Text>(finder);
    expect(texto.style?.color, const Color(0xFF9A7B0A));
    expect(tester.takeException(), isNull);
  });
}
