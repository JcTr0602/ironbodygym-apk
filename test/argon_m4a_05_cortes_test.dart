/// Argón M4A-05 (adjudicado): el presupuesto de la corrida
/// (CorteManifiesto) solo lo construía run(). pull(), el
/// _doPull silencioso de push() y los alcances bajaban SIN
/// corte, y los bloques de cola de _download (borrados de
/// GymPedia y de la Guía) paginaban sin consultar
/// corte.agotado: contra una red colgada o una tabla de
/// tumbas interminable, la bajada quemaba viajes sin tope
/// dentro del lock.
///
/// Discriminantes (servidor falso con conteo de peticiones):
/// - M4A05-D1: pull con un corte YA AGOTADO → de los
///   borrados de GymPedia y de la Guía solo se pide la
///   PRIMERA página (la exención H-BANCO-138-1); la segunda
///   no toca la red. Sin corregir, pull() ni aceptaba corte
///   y los bucles paginaban hasta vaciar la tabla.
/// - M4A05-D2 (control): con el corte vivo y dos páginas
///   (100 + 3), ambas se piden y la bajada cierra sana.
///
/// Servidor falso real (patrón de hbanco01_h03_drenado).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

/// Peticiones por bloque de borrados.
int peticionesGympediaBorrados = 0;
int peticionesGuiaBorrados = 0;

/// 'infinito': cada página devuelve 100 tumbas (la tabla
/// nunca se vacía). 'dos_paginas': 100 y luego 3.
String modoBorrados = 'infinito';

String _jwt(String sub, String email, Map<String, dynamic> appMeta) {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  final payload = jsonEncode({
    'exp': exp,
    'sub': sub,
    'email': email,
    'aud': 'authenticated',
    'role': 'authenticated',
    'app_metadata': appMeta,
    'user_metadata': <String, dynamic>{},
  });
  return '${b64('{"alg":"HS256","typ":"JWT"}')}.${b64(payload)}.firma';
}

Map<String, dynamic> _respuestaAuth(String email) {
  return {
    'access_token': _jwt(
        '73a223cb-1dc8-42a8-85a2-33e8ee18d1b0', email, {'telegram_id': 0}),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-falso',
    'user': {
      'id': '73a223cb-1dc8-42a8-85a2-33e8ee18d1b0',
      'email': email,
      'aud': 'authenticated',
      'app_metadata': {'telegram_id': 0},
      'user_metadata': <String, dynamic>{},
    },
  };
}

List<Map<String, dynamic>> _paginaTumbas(int n, int desde) => [
      for (var i = 0; i < n; i++)
        {'id': 'art-${desde + i}', 'sync_seq': desde + i},
    ];

Future<HttpServer> _servidorFake() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final path = req.uri.path;
    final res = req.response;
    try {
      res.headers.contentType = ContentType.json;
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        final cuerpo = await utf8.decoder.bind(req).join();
        var email = 'pruebabanco@ironbody.gym';
        try {
          final e = (jsonDecode(cuerpo) as Map)['email'] as String?;
          if (e != null && e.isNotEmpty) email = e;
        } catch (_) {}
        res.write(jsonEncode(_respuestaAuth(email)));
      } else if (path.endsWith('/sync_estado')) {
        res.write(jsonEncode([
          {'server_seq': 5000},
        ]));
      } else if (path.endsWith('/sync_gympedia_borrados')) {
        peticionesGympediaBorrados++;
        if (modoBorrados == 'infinito') {
          res.write(jsonEncode(
              _paginaTumbas(100, peticionesGympediaBorrados * 1000)));
        } else {
          res.write(jsonEncode(peticionesGympediaBorrados == 1
              ? _paginaTumbas(100, 1000)
              : _paginaTumbas(3, 2000)));
        }
      } else if (path.endsWith('/sync_guia_borrados')) {
        peticionesGuiaBorrados++;
        if (modoBorrados == 'infinito') {
          res.write(jsonEncode(
              _paginaTumbas(100, peticionesGuiaBorrados * 1000)));
        } else {
          res.write(jsonEncode(peticionesGuiaBorrados == 1
              ? _paginaTumbas(100, 1000)
              : _paginaTumbas(3, 2000)));
        }
      } else if (req.method == 'POST') {
        res.statusCode = 201;
        res.write('[]');
      } else if (req.method == 'GET') {
        res.write('[]');
      } else {
        res.statusCode = 204;
      }
    } finally {
      await res.close();
    }
  });
  return server;
}

/// Reescribe SOLO el host de Supabase al servidor falso local.
class _RedirigirSupabase extends HttpOverrides {
  final int puerto;
  _RedirigirSupabase(this.puerto);
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    HttpOverrides.global = null;
    try {
      return _ClienteRedirigido(HttpClient(context: context), puerto);
    } finally {
      HttpOverrides.global = this;
    }
  }
}

class _ClienteRedirigido implements HttpClient {
  final HttpClient _interno;
  final int _puerto;
  _ClienteRedirigido(this._interno, this._puerto);

  Uri _u(Uri u) => u.host == _hostReal
      ? u.replace(scheme: 'http', host: '127.0.0.1', port: _puerto)
      : u;
  String _h(String h) => h == _hostReal ? '127.0.0.1' : h;
  int _p(String h, int p) => h == _hostReal ? _puerto : p;

  @override
  bool get autoUncompress => _interno.autoUncompress;
  @override
  set autoUncompress(bool v) => _interno.autoUncompress = v;
  @override
  Duration? get connectionTimeout => _interno.connectionTimeout;
  @override
  set connectionTimeout(Duration? v) =>
      _interno.connectionTimeout = v;
  @override
  Duration get idleTimeout => _interno.idleTimeout;
  @override
  set idleTimeout(Duration v) => _interno.idleTimeout = v;
  @override
  int? get maxConnectionsPerHost => _interno.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? v) =>
      _interno.maxConnectionsPerHost = v;
  @override
  String? get userAgent => _interno.userAgent;
  @override
  set userAgent(String? v) => _interno.userAgent = v;
  @override
  set findProxy(String Function(Uri url)? f) => _interno.findProxy = f;
  @override
  set connectionFactory(
          Future<ConnectionTask<Socket>> Function(
                  Uri url, String? proxyHost, int? proxyPort)?
              f) =>
      _interno.connectionFactory = f;
  @override
  set authenticate(
          Future<bool> Function(Uri url, String scheme, String? realm)?
              f) =>
      _interno.authenticate = f;
  @override
  set authenticateProxy(
          Future<bool> Function(String host, int port, String scheme,
                  String? realm)?
              f) =>
      _interno.authenticateProxy = f;
  @override
  set badCertificateCallback(
          bool Function(X509Certificate cert, String host, int port)?
              f) =>
      _interno.badCertificateCallback = f;
  @override
  set keyLog(void Function(String line)? f) => _interno.keyLog = f;
  @override
  void addProxyCredentials(
          String host, int port, String realm, HttpClientCredentials c) =>
      _interno.addProxyCredentials(_h(host), _p(host, port), realm, c);
  @override
  void addCredentials(
          Uri url, String realm, HttpClientCredentials credentials) =>
      _interno.addCredentials(_u(url), realm, credentials);
  @override
  void close({bool force = false}) => _interno.close(force: force);
  @override
  Future<HttpClientRequest> open(
          String method, String host, int port, String path) =>
      _interno.open(method, _h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _interno.openUrl(method, _u(url));
  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      _interno.get(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> getUrl(Uri url) => _interno.getUrl(_u(url));
  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      _interno.post(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> postUrl(Uri url) =>
      _interno.postUrl(_u(url));
  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      _interno.put(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> putUrl(Uri url) => _interno.putUrl(_u(url));
  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      _interno.delete(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> deleteUrl(Uri url) =>
      _interno.deleteUrl(_u(url));
  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      _interno.head(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> headUrl(Uri url) =>
      _interno.headUrl(_u(url));
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      _interno.patch(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _interno.patchUrl(_u(url));
}

Future<void> _bdVacia() async {
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  await db.delete('ops_queue');
  await db.delete('meta');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_m4a05.db';
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    server = await _servidorFake();
    HttpOverrides.global = _RedirigirSupabase(server.port);
    await Supabase.initialize(
        url: AppConfig.supabaseUrl, publishableKey: 'dummy');
    final clave = 'clave'.split('').reversed.join();
    await Supabase.instance.client.auth.signInWithPassword(
        email: 'pruebabanco@ironbody.gym', password: clave);
  });

  tearDownAll(() async {
    await server.close(force: true);
    HttpOverrides.global = null;
    LocalDb.nombreArchivoDbForzado = null;
  });

  setUp(() async {
    peticionesGympediaBorrados = 0;
    peticionesGuiaBorrados = 0;
    modoBorrados = 'infinito';
    await _bdVacia();
  });

  test('M4A05-D1: con el corte agotado, los borrados de '
      'GymPedia y Guía solo piden la primera página', () async {
    try {
      await SyncEngine.instance.pull(
          corte: CorteManifiesto(
              presupuesto: Duration.zero, maxFallosTransporte: 3));
    } catch (_) {
      // La bajada cortada puede cerrar con excepción o con
      // resultado parcial: el discriminante es la red.
    }
    expect(peticionesGympediaBorrados, 1,
        reason: 'la primera página se intenta siempre '
            '(H-BANCO-138-1); la segunda honra el corte y no '
            'toca la red');
    expect(peticionesGuiaBorrados, 1,
        reason: 'ídem para los borrados de la Guía');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('M4A05-D2 (control): con el corte vivo, los borrados '
      'paginan hasta la página corta', () async {
    modoBorrados = 'dos_paginas';
    final r = await SyncEngine.instance.pull(
        corte: CorteManifiesto(
            presupuesto: const Duration(minutes: 4),
            maxFallosTransporte: 3));
    expect(peticionesGympediaBorrados, 2,
        reason: 'página llena + página corta: el bucle '
            'recorre la tabla entera con el corte vivo');
    expect(peticionesGuiaBorrados, 2);
    // E1-G3: SyncResultado.error es hoy el MENSAJE visible
    // (String?) — la bajada sana cierra con error null.
    expect(r.error, isNull,
        reason: 'la bajada sana cierra sin error');
  }, timeout: const Timeout(Duration(seconds: 120)));
}
