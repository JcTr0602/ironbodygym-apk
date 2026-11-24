/// Argón M4A-07 (adjudicado): dos defectos del bloque
/// sync_borrados de _download.
///
/// A) El borrado era INCONDICIONAL: una tumba con seq 300
/// borraba la fila local aunque su sync_seq fuera 900
/// (recreada/republicada DESPUÉS de la tumba). GymPedia y
/// la Guía ya condicionaban por seq (gympediaAplicarTumba
/// / guiaAplicarTumba); el bloque general no.
/// B) El fallo de UNA fila quedaba invisible: el catch por
/// fila la topaba en silencio y al cierre la meta
/// wm_err_borrados se limpiaba igual — Salud decía «OK»
/// con el atasco vivo (el atasco SÍ se reintenta solo:
/// el defecto era la invisibilidad, no el congelamiento).
///
/// Discriminantes (servidor falso):
/// - M4A07-D1: tumba seq 300 contra fila local seq 900 →
///   la fila SOBREVIVE; contra fila seq 200 → cae.
/// - M4A07-D2: una fila de borrado malformada → tras el
///   pull, wm_err_borrados queda ESCRITA (no limpia).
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

/// Cuerpo JSON que devuelve sync_borrados en cada test.
String borradosPayload = '[]';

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
      } else if (path.endsWith('/sync_borrados')) {
        res.write(borradosPayload);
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
  await db.delete('clientes');
}

Future<void> _sembrarCliente(Database db, int id, int seq) async {
  await db.insert('clientes', {
    'id': id,
    'data': jsonEncode({'id': id, 'nombre': 'Cliente M4A07 $id'}),
    'sync_seq': seq,
  });
}

Future<bool> _existeCliente(int id) async {
  final filas =
      await LocalDb.instance.mirrorPorIds('clientes', [id]);
  return filas.isNotEmpty;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_m4a07.db';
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
    borradosPayload = '[]';
    await _bdVacia();
  });

  test('M4A07-D1: la tumba solo borra si la fila local no '
      'es más nueva que la tumba', () async {
    final raw = await LocalDb.instance.db;
    await _sembrarCliente(raw, 42, 900); // recreado tras la tumba
    await _sembrarCliente(raw, 43, 200); // anterior a la tumba
    borradosPayload = jsonEncode([
      {'entidad': 'clientes', 'entidad_id': 42, 'sync_seq': 300},
      {'entidad': 'clientes', 'entidad_id': 43, 'sync_seq': 300},
    ]);

    await SyncEngine.instance.pull();

    expect(await _existeCliente(42), isTrue,
        reason: 'la fila recreada (seq 900 > tumba 300) '
            'sobrevive: el borrado va condicionado por seq');
    expect(await _existeCliente(43), isFalse,
        reason: 'la fila vieja (seq 200 <= tumba 300) cae');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('M4A07-D2: una fila de borrado que falla deja '
      'wm_err_borrados escrita (visible en Salud)', () async {
    borradosPayload = jsonEncode(['fila-mala-no-es-mapa']);

    await SyncEngine.instance.pull();

    final err = await LocalDb.instance.getMeta('wm_err_borrados');
    expect(err, isNotNull);
    expect(err, isNotEmpty,
        reason: 'el atasco de borrados ya no se limpia en '
            'silencio: la meta de error describe la fila '
            'sin aplicar');
  }, timeout: const Timeout(Duration(seconds: 120)));
}
