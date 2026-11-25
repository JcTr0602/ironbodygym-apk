/// 1.39 · Optimización de sync (adjudicación N1 nº 18) —
/// CAZADOR de la corrección viva de conteos:
///
/// La vista viva `public.sync_estado` expone la columna
/// `conteos` (recortada a NULL para no-admin); NO existe
/// `conteos_espejo`. La app pedía `conteos_espejo` en cada
/// ciclo y en cada rol: PostgREST respondía 400 y la meta
/// `conteos_espejo_publicados` jamás se poblaba.
///
/// Este test conduce el pull REAL contra un doble que
/// reproduce el contrato vivo (solo conoce `conteos`) y
/// afirma:
/// 1. con sesión admin, el pull pide `select=conteos`, NUNCA
///    `conteos_espejo`, y la meta se puebla con el mapa
///    servido;
/// 2. con sesión de entrenador, el pull NO pide conteos
///    (la guarda de admin ahorra el viaje) y la meta queda
///    sin poblar.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

/// Peticiones que vio el doble (método + path + query).
final List<String> registro = [];

/// Conteos que el doble publica en la columna viva.
const _conteosServidos = <String, dynamic>{
  'clientes': 191,
  'pagos': 4321,
  'sync_clientes': 191,
};

String _jwtConExp(int exp, String email) {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  return '${b64('{"alg":"HS256","typ":"JWT"}')}'
      '.${b64('{"exp":$exp,"sub":"uuid-$email",'
          '"email":"$email","aud":"authenticated"}')}'
      '.firma';
}

Map<String, dynamic> _respuestaAuth(String email) {
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  final esAdmin = email.startsWith('jctr0602');
  return {
    'access_token': _jwtConExp(exp, email),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-falso',
    'user': {
      'id': 'uuid-$email',
      'email': email,
      'aud': 'authenticated',
      'app_metadata': {
        'provider': 'email',
        if (esAdmin) 'rol': 'admin' else 'rol': 'entrenador',
      },
      'user_metadata': <String, dynamic>{},
    },
  };
}

Future<HttpServer> _servidorFake() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      final cuerpo = await utf8.decoder.bind(req).join();
      registro.add('${req.method} $path?${req.uri.query}');
      res.headers.contentType = ContentType.json;
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        final email =
            (jsonDecode(cuerpo) as Map)['email'] as String? ?? '';
        res.write(jsonEncode(_respuestaAuth(email)));
      } else if (req.method == 'GET' &&
          path.endsWith('/rest/v1/sync_estado')) {
        final select = req.uri.queryParameters['select'] ?? '';
        if (select.contains('actividad_serie')) {
          res.write(jsonEncode([
            {'actividad_serie': <dynamic>[]}
          ]));
        } else if (select.contains('conteos')) {
          // El doble conoce SOLO la columna viva `conteos`,
          // como la vista real.
          res.write(jsonEncode([
            {'conteos': _conteosServidos}
          ]));
        } else {
          res.write(jsonEncode([
            {
              'id': 1,
              'server_seq': 500,
              'ajustes': <String, dynamic>{},
              'usuarios': <dynamic>[],
              'actividad': <dynamic>[],
            }
          ]));
        }
      } else if (req.method == 'GET') {
        res.write('[]');
      } else if (req.method == 'POST') {
        res.statusCode = 201;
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

/// Reescribe SOLO el host de Supabase al servidor falso local
/// (mismo arnés que fase1_correcciones_sync_test).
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
          Future<bool> Function(
                  String host, int port, String scheme, String? realm)?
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
  void addProxyCredentials(String host, int port, String realm,
          HttpClientCredentials c) =>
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
  Future<HttpClientRequest> delete(
          String host, int port, String path) =>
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
  Future<HttpClientRequest> patch(
          String host, int port, String path) =>
      _interno.patch(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _interno.patchUrl(_u(url));
}

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_opt_sync_conteos.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = 'test_opt_sync_conteos.db';
    server = await _servidorFake();
    HttpOverrides.global = _RedirigirSupabase(server.port);
    await Supabase.initialize(
        url: AppConfig.supabaseUrl, publishableKey: 'dummy');
  });

  tearDownAll(() async {
    HttpOverrides.global = null;
    await server.close(force: true);
  });

  test(
      'CONTEOS-01 · admin: el pull pide la columna viva '
      '`conteos` y puebla la meta; jamás pide conteos_espejo',
      () async {
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'jctr0602@ironbody.gym',
      password: 'falso',
    );
    expect(AuthService().isAdmin, isTrue);
    await _bdVacia();
    registro.clear();
    await SyncEngine.instance.pull();
    final peticionesEstado = registro
        .where((r) => r.contains('/rest/v1/sync_estado'))
        .toList();
    expect(
        peticionesEstado.any((r) => r.contains('select=conteos')),
        isTrue,
        reason: 'el pull admin debe pedir la columna viva');
    expect(
        registro.any((r) => r.contains('conteos_espejo')), isFalse,
        reason: 'ninguna petición puede nombrar la columna '
            'inexistente (400 perpetuo del hallazgo)');
    final meta =
        await LocalDb.instance.getMeta('conteos_espejo_publicados');
    expect(meta, isNotNull,
        reason: 'la meta del Centro debe poblarse por fin');
    expect(jsonDecode(meta!), _conteosServidos);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test(
      'CONTEOS-02 · entrenador: el pull NO pide conteos y la '
      'meta queda sin poblar', () async {
    await Supabase.instance.client.auth.signOut();
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'duany@ironbody.gym',
      password: 'falso',
    );
    expect(AuthService().isAdmin, isFalse);
    await _bdVacia();
    registro.clear();
    await SyncEngine.instance.pull();
    expect(
        registro.any((r) =>
            r.contains('/rest/v1/sync_estado') &&
            r.contains('select=conteos')),
        isFalse,
        reason: 'la guarda de admin ahorra el viaje: la vista '
            'recorta conteos a NULL para no-admin');
    expect(
        await LocalDb.instance.getMeta('conteos_espejo_publicados'),
        isNull);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
