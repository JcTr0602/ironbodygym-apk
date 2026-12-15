/// SYNC-OPT-02 (1.51): bandera de pull protegido DURABLE.
///
/// Hasta la 1.50 `_pullProtegidoPendiente` era solo RAM: si el
/// proceso moría entre el armado (rechazo de una mutación sobre
/// cliente existente) y el consumo de fin de ciclo, el remedio
/// se perdía para siempre y el espejo conservaba la pintura
/// optimista falsa. Discriminantes del pliego:
///
/// - D1: armar + muerte simulada (se descarta la vida: la RAM
///   se limpia sin tocar la meta) → la nueva vida rehidrata
///   desde la meta, el remedio corre EXACTAMENTE 1 vez y la
///   meta queda limpia.
/// - D2: fallo de red en el consumo de la 1ª vida → la meta
///   durable queda intacta; la 2ª vida lo corre y limpia.
/// - D3: SessionExpired en el consumo → la meta NO se limpia
///   (no cuenta como remedio) y no hay reintentos en caliente.
///
/// Servidor falso sintético (patrón de la casa, el de
/// hbanco01_h03_drenado_test.dart).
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
const _kMeta = 'pull_protegido_pendiente';

/// Peticiones GET a sync_estado servidas (el pull protegido
/// corre un _doPull completo: cada consumo real paga ≥1).
int getSyncEstado = 0;

/// Modo del GET sync_estado: 'ok' | '401'.
String syncEstadoModo = 'ok';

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
    'access_token': _jwt('73a223cb-1dc8-42a8-85a2-33e8ee18d1b0', email,
        {'telegram_id': 0}),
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

Future<HttpServer> _servidorFake({int puerto = 0}) async {
  final server =
      await HttpServer.bind(InternetAddress.loopbackIPv4, puerto);
  server.listen((req) async {
    final path = req.uri.path;
    final res = req.response;
    try {
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        final cuerpo = await utf8.decoder.bind(req).join();
        final email =
            (jsonDecode(cuerpo) as Map)['email'] as String? ?? '';
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(_respuestaAuth(email)));
      } else if (req.method == 'GET' && syncEstadoModo == '500') {
        // Red caída a efectos del pull: todo GET 500 (la
        // lectura de sync_estado no confirma seq y la bajada
        // no puede sellar éxito).
        res.statusCode = 500;
        res.headers.contentType = ContentType.json;
        res.write('{"message":"boom transporte"}');
      } else if (req.method == 'GET' && syncEstadoModo == '401') {
        // Sesión muerta de verdad: TODO GET responde 401 (el
        // de sync_estado solo sería tolerado por _download;
        // el de una tabla lanza SessionExpired en _doPull).
        res.statusCode = 401;
        res.headers.contentType = ContentType.json;
        res.write('{"message":"JWT expired"}');
      } else if (req.method == 'GET' && path.endsWith('/sync_estado')) {
        getSyncEstado++;
        res.headers.contentType = ContentType.json;
        {
          res.write(jsonEncode([
            {
              'server_seq': 5,
              'ajustes': <String, dynamic>{},
              'usuarios': <dynamic>[],
              'tablas_seq': <String, dynamic>{},
            }
          ]));
        }
      } else if (req.method == 'POST') {
        res.statusCode = 201;
        res.write('[]');
      } else if (req.method == 'GET') {
        res.headers.contentType = ContentType.json;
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
  set connectionTimeout(Duration? v) => _interno.connectionTimeout = v;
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
  Future<HttpClientRequest> postUrl(Uri url) => _interno.postUrl(_u(url));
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
  Future<HttpClientRequest> headUrl(Uri url) => _interno.headUrl(_u(url));
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      _interno.patch(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _interno.patchUrl(_u(url));
}

Future<void> _entrarComo(String email) async {
  final clave = 'clave'.split('').reversed.join();
  await Supabase.instance.client.auth
      .signInWithPassword(email: email, password: clave);
}

Future<void> _bdVacia() async {
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  await db.delete('ops_queue');
  await db.delete('meta');
  await db.delete('clientes');
  SyncEngine.instance.limpiarPullProtegidoParaTest();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_sync_opt02.db';
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    server = await _servidorFake();
    HttpOverrides.global = _RedirigirSupabase(server.port);
    await Supabase.initialize(
        url: AppConfig.supabaseUrl, publishableKey: 'dummy');
  });

  tearDownAll(() async {
    await server.close(force: true);
    HttpOverrides.global = null;
    LocalDb.nombreArchivoDbForzado = null;
  });

  setUp(() async {
    getSyncEstado = 0;
    syncEstadoModo = 'ok';
    await _bdVacia();
  });

  test('D1: armado durable + muerte simulada → la nueva vida '
      'rehidrata, corre el remedio 1 vez y limpia la meta',
      () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    final local = LocalDb.instance;
    final engine = SyncEngine.instance;

    // Vida 1: se arma el remedio (p. ej. rechazo protegido).
    await engine.armarPullProtegidoParaTest('test_d1');
    expect(engine.pullProtegidoPendienteParaTest, isTrue);
    expect(await local.getMeta(_kMeta), '1',
        reason: 'el armado escribe la meta durable: sin ella '
            'la muerte del proceso pierde el remedio');

    // MUERTE SIMULADA: la vida se descarta (RAM a cero, como
    // un proceso nuevo); la meta sobrevive en la BD.
    engine.limpiarPullProtegidoParaTest();
    expect(engine.pullProtegidoPendienteParaTest, isFalse);
    expect(await local.getMeta(_kMeta), '1');

    // Vida 2: rehidratación monotónica al arranque.
    await engine.rehidratarPullProtegidoParaTest();
    expect(engine.pullProtegidoPendienteParaTest, isTrue,
        reason: 'la nueva vida repone la bandera desde la meta');

    // El consumo corre el remedio exactamente 1 vez…
    final antes = getSyncEstado;
    await engine.consumirPullProtegidoParaTest();
    expect(getSyncEstado, greaterThan(antes),
        reason: 'el pull protegido corrió tras rehidratar');
    expect(await local.getMeta(_kMeta), isNot('1'),
        reason: 'tras el éxito, la meta queda limpia');
    expect(engine.pullProtegidoPendienteParaTest, isFalse);

    // …y un segundo consumo no repite nada.
    final despues = getSyncEstado;
    await engine.consumirPullProtegidoParaTest();
    expect(getSyncEstado, despues,
        reason: 'sin pendiente no hay segundo pull');
  }, timeout: const Timeout(Duration(seconds: 180)));

  test('D2: fallo de red en el consumo → durable intacta; '
      'la siguiente vida lo corre', () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    final local = LocalDb.instance;
    final engine = SyncEngine.instance;

    await engine.armarPullProtegidoParaTest('test_d2');
    expect(await local.getMeta(_kMeta), '1');

    // Red caída: todo GET responde 500 — el pull protegido
    // no confirma server_seq y no puede sellar éxito.
    syncEstadoModo = '500';
    await engine.consumirPullProtegidoParaTest();
    expect(await local.getMeta(_kMeta), '1',
        reason: 'un pull que no tuvo éxito NO limpia la meta');

    // Vuelve la red: la siguiente vida lo corre.
    syncEstadoModo = 'ok';
    engine.limpiarPullProtegidoParaTest();
    await engine.rehidratarPullProtegidoParaTest();
    expect(engine.pullProtegidoPendienteParaTest, isTrue);
    await engine.consumirPullProtegidoParaTest();
    expect(await local.getMeta(_kMeta), isNot('1'));
  }, timeout: const Timeout(Duration(seconds: 180)));

  test('D3: SessionExpired en el consumo → durable intacta, '
      'sin contar como remedio', () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    final local = LocalDb.instance;
    final engine = SyncEngine.instance;

    await engine.armarPullProtegidoParaTest('test_d3');
    syncEstadoModo = '401';
    await engine.consumirPullProtegidoParaTest();
    expect(await local.getMeta(_kMeta), '1',
        reason: 'SessionExpired no limpia: el remedio sobrevive '
            'a la reautenticación');
  }, timeout: const Timeout(Duration(seconds: 180)));
}


