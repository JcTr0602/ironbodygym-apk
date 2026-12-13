// 1.50 · A2-16·C (comprobar-y-encolar atómico: dos toques
// concurrentes = una sola op) y A2-23·C (mias() con la
// lectura de ops locales rota: espejo + bandera de
// «pendientes locales no leídos», sin ausencia falsa).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/bloque3.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// flutter_test instala un HttpClient simulado (400 a
/// todo): para el servidor falso local, el cliente real
/// (patrón de ajustes_argon_128_test).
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

String _jwtFalso(String email, String sub) {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  return '${b64('{"alg":"HS256","typ":"JWT"}')}'
      '.${b64('{"exp":$exp,"sub":"$sub","email":"$email","aud":"authenticated"}')}'
      '.firma';
}

Future<HttpServer> _servidorFake() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    try {
      if (req.method == 'POST' && req.uri.path.endsWith('/auth/v1/token')) {
        final cuerpo = await utf8.decoder.bind(req).join();
        final datos = jsonDecode(cuerpo) as Map<String, dynamic>;
        final email = '${datos['email'] ?? ''}';
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({
          'access_token': _jwtFalso(email, 'uuid-entrenador-a'),
          'token_type': 'bearer',
          'expires_in': 3600,
          'refresh_token': 'refresh-falso',
          'user': {
            'id': 'uuid-entrenador-a',
            'email': email,
            'aud': 'authenticated',
            'app_metadata': {'telegram_id': 111111},
            'user_metadata': {},
          },
        }));
      } else {
        res.headers.contentType = ContentType.json;
        res.write('[]');
      }
    } finally {
      await res.close();
    }
  });
  return server;
}

Future<Database> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;

  setUpAll(() async {
    HttpOverrides.global = _HttpReal();
    server = await _servidorFake();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://${server.address.host}:${server.port}',
      anonKey: 'anon-falsa',
    );
    await Supabase.instance.client.auth.signInWithPassword(
        email: 'duany@ironbody.gym', password: 'da-igual');
  });

  tearDownAll(() async {
    await server.close(force: true);
  });

  test('sesión falsa activa', () {
    expect(AuthService().telegramId, 111111);
  });

  test('A2-16·C · dos pedir() de adelanto concurrentes: una sola op',
      () async {
    await _abrirDbVacia();
    await Future.wait([
      SolicitudesAdelantoService.instance
          .pedir(monto: 500, motivo: 'transporte'),
      SolicitudesAdelantoService.instance
          .pedir(monto: 500, motivo: 'transporte'),
    ]);
    final ops = await LocalDb.instance
        .opsDeTipo(kTipoOpSolicitarAdelanto);
    expect(ops, hasLength(1));
  });

  test('A2-16·C · dos pedir() de relleno concurrentes: una sola op',
      () async {
    await _abrirDbVacia();
    await Future.wait([
      SolicitudesRellenoService.instance.pedir(suplementoId: 5),
      SolicitudesRellenoService.instance.pedir(suplementoId: 5),
    ]);
    final ops =
        await LocalDb.instance.opsDeTipo(kTipoOpSolicitarRelleno);
    expect(ops, hasLength(1));
  });

  test('A2-23·C · mias() con ops_queue ilegible: devuelve el espejo '
      'y levanta la bandera, sin lanzar', () async {
    final db = await _abrirDbVacia();
    await db.execute('DROP TABLE ops_queue');
    final lista = await SolicitudesAdelantoService.instance.mias();
    expect(lista, isEmpty,
        reason: 'el espejo (vacío) se sigue mostrando');
    expect(
        SolicitudesAdelantoService.instance.pendientesLocalesNoLeidos,
        isTrue,
        reason: 'pero NO se afirma que no haya pendientes '
            'locales: la bandera queda levantada');
    expect(
        await LocalDb.instance
            .getMeta('diag_pendientes_no_leidos_adelanto'),
        isNotNull);
  });
}
