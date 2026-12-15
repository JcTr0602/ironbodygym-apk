/// SYNC-OPT-03 (1.51): confirmación ligera en UN viaje.
///
/// Hasta la 1.50 `_doPullConfirmacion` hacía su GET de estado
/// (server_seq,ajustes,usuarios) y luego `_leerMapaTablasSeq()`
/// hacía OTRO a la misma fila (select=tablas_seq). Discriminantes
/// del pliego, contando peticiones en el transporte falso:
///
/// - C1 (servidor moderno): la confirmación paga 1 solo GET a
///   sync_estado y la compuerta usa ESE mapa (hay novedad de
///   incidencias en el mapa → las 4 sub-bajadas corren).
/// - C2 (servidor viejo, sin la columna): el GET fusionado cae
///   con 400 nombrando tablas_seq → respaldo al select ligero:
///   2 GET en total, el estado se aplica y el comportamiento es
///   el de hoy (sin mapa no hay compuerta). La 2ª confirmación
///   ya NO paga el GET fallido (memoria en RAM): 1 GET más.
/// - C3: 401 en el GET fusionado = SessionExpired, 0 GET de
///   respaldo, 0 avance de watermarks.
/// - C4: fila nula ([]) ≠ fallo: la confirmación vuelve con 0
///   sin lanzar.
///
/// Servidor falso sintético (patrón de la casa).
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

/// Modo del servidor falso: 'moderno' | 'viejo' | '401' | 'vacio'.
String modoServidor = 'moderno';

/// GETs a sync_estado, separados por si el select pide la
/// columna tablas_seq (fusionado o el del mapa suelto).
int getEstadoFusionado = 0;
int getEstadoLigero = 0;

/// GETs a cada endpoint de incidencias.
final Map<String, int> getIncidencias = {};

void _contarIncidencias(String path) {
  for (final t in [
    'sync_incidencias_tipos',
    'sync_incidencias_comentarios',
    'sync_incidencias_fotos',
    'sync_incidencias',
  ]) {
    if (path.endsWith('/$t')) {
      getIncidencias[t] = (getIncidencias[t] ?? 0) + 1;
      return;
    }
  }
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
      } else if (req.method == 'GET' && path.endsWith('/sync_estado')) {
        final select = req.uri.queryParameters['select'] ?? '';
        final fusionado = select.contains('tablas_seq');
        if (fusionado) {
          getEstadoFusionado++;
        } else {
          getEstadoLigero++;
        }
        res.headers.contentType = ContentType.json;
        if (modoServidor == '401') {
          res.statusCode = 401;
          res.write('{"message":"JWT expired"}');
        } else if (modoServidor == 'viejo' && fusionado) {
          res.statusCode = 400;
          res.write(jsonEncode({
            'code': '42703',
            'message':
                'column sync_estado.tablas_seq does not exist',
          }));
        } else if (modoServidor == 'vacio') {
          res.write('[]');
        } else {
          res.write(jsonEncode([
            {
              'server_seq': 50,
              'ajustes': <String, dynamic>{'marca_opt03': 'si'},
              'usuarios': <dynamic>[],
              if (fusionado)
                'tablas_seq': <String, dynamic>{
                  'sync_incidencias_tipos': 10,
                  'sync_incidencias': 10,
                  'sync_incidencias_comentarios': 10,
                  'sync_incidencias_fotos': 10,
                },
            }
          ]));
        }
      } else if (req.method == 'POST') {
        res.statusCode = 201;
        res.write('[]');
      } else if (req.method == 'GET') {
        _contarIncidencias(path);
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
  SyncEngine.instance.olvidarServidorSinTablasSeqParaTest();
}


void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_sync_opt03.db';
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
    modoServidor = 'moderno';
    getEstadoFusionado = 0;
    getEstadoLigero = 0;
    getIncidencias.clear();
    await _bdVacia();
  });

  test('C1: servidor moderno → 1 GET a sync_estado y la '
      'compuerta usa ese mapa (bajan las incidencias)', () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    await SyncEngine.instance.doPullConfirmacionParaTest();
    expect(getEstadoFusionado, 1,
        reason: 'la lectura fusionada es el ÚNICO viaje a '
            'sync_estado de la confirmación');
    expect(getEstadoLigero, 0,
        reason: 'sin segundo GET ligero ni GET del mapa suelto');
    for (final t in [
      'sync_incidencias_tipos',
      'sync_incidencias',
      'sync_incidencias_comentarios',
      'sync_incidencias_fotos',
    ]) {
      expect(getIncidencias[t] ?? 0, greaterThanOrEqualTo(1),
          reason: 'la compuerta vio la novedad de $t en el mapa '
              'fusionado y su sub-bajada corrió');
    }
  }, timeout: const Timeout(Duration(seconds: 180)));

  test('C2: servidor viejo (400 nombra tablas_seq) → respaldo '
      'ligero, estado aplicado, y la memoria evita repetir el '
      'GET fallido', () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    modoServidor = 'viejo';
    await SyncEngine.instance.doPullConfirmacionParaTest();
    expect(getEstadoFusionado, 1);
    expect(getEstadoLigero, 1,
        reason: 'respaldo al select ligero de hoy: 2 GET en '
            'total, como el servidor viejo pagaba antes');
    final ajustes = await LocalDb.instance.getAjustes();
    expect(ajustes['marca_opt03'], 'si',
        reason: 'el estado del respaldo SÍ se aplicó');
    // Sin mapa no hay compuerta: como hoy, las incidencias no
    // bajan por la confirmación ligera.
    expect(getIncidencias, isEmpty);

    // 2ª confirmación: la memoria en RAM ahorra el GET fallido.
    await SyncEngine.instance.doPullConfirmacionParaTest();
    expect(getEstadoFusionado, 1,
        reason: 'el GET condenado no se repite en esta sesión');
    expect(getEstadoLigero, 2);
  }, timeout: const Timeout(Duration(seconds: 180)));

  test('C3: 401 en el fusionado → SessionExpired, sin respaldo '
      'y sin avance', () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    modoServidor = '401';
    await expectLater(
      SyncEngine.instance.doPullConfirmacionParaTest(),
      throwsA(isA<SessionExpired>()),
    );
    expect(getEstadoFusionado, greaterThanOrEqualTo(1),
        reason: 'el fusionado se intentó (≥1: _reqAuth reintenta '
            'una vez con token refrescado antes de declarar la '
            'sesión muerta, como en todo el motor)');
    expect(getEstadoLigero, 0,
        reason: 'la sesión muerta no paga GET de respaldo');
    expect(
        await LocalDb.instance.getWatermarkTabla('incidencias'), 0,
        reason: 'sin avance de watermarks');
    expect(getIncidencias, isEmpty);
  }, timeout: const Timeout(Duration(seconds: 180)));

  test('C4: fila nula ([]) no es fallo', () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    modoServidor = 'vacio';
    final n = await SyncEngine.instance.doPullConfirmacionParaTest();
    expect(n, 0);
    expect(getEstadoFusionado, 1);
  }, timeout: const Timeout(Duration(seconds: 180)));
}
