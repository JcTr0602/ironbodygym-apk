/// SYNC-1 A-08 (auditoría Neon 4, CONFIRMADA):
/// sincronizarScopeDetallado no capturaba la SessionExpired
/// que VUELA (la de _doPush/_uploadOps al reintentar tras el
/// refresco, o la de los pulls de incidencias): caía en el
/// catch genérico, que la traducía como error desconocido,
/// persistía el código equivocado y — lo grave — nunca
/// llamaba a _sesionVencida(): la sesión local no se retiraba
/// y la app no mandaba al login. run() y push() sí tienen la
/// rama; el alcance era el único camino sin ella.
///
/// Conductual contra el doble: el POST de la op responde
/// 401, el refresco de token SÍ funciona (200) y el reintento
/// vuelve a dar 401 ⇒ _reqAuth lanza SessionExpired dentro
/// del alcance. Con el arreglo: el alcance cierra con error,
/// el registro persistido dice sesion_invalida/sesion y la
/// sesión local queda retirada. Sin el arreglo: el código
/// persistido es el genérico y la sesión sigue «viva».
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

const _dbA08 = 'test_corr_sync1_a08.db';
const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';
const _uuidOp = 'a08-op-sesion-0001';

class _ServidorFalso {
  HttpServer? _srv;
  int postsOps = 0;

  int get puerto => _srv!.port;

  Future<void> arrancar() async {
    _srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _srv!.listen(_atender);
  }

  Future<void> cerrar() async => _srv?.close(force: true);

  void _responder(HttpRequest req, int status, Object? cuerpo) {
    req.response.statusCode = status;
    req.response.headers.contentType = ContentType.json;
    req.response.write(cuerpo is String ? cuerpo : jsonEncode(cuerpo));
    req.response.close();
  }

  String _jwt() {
    String b64(String s) =>
        base64Url.encode(utf8.encode(s)).replaceAll('=', '');
    final exp =
        (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
    return '${b64('{"alg":"HS256","typ":"JWT"}')}'
        '.${b64('{"exp":$exp,"sub":"uuid-dueno",'
            '"email":"jctr0602@ironbody.gym","aud":"authenticated",'
            '"app_metadata":{"telegram_id":0}}')}'
        '.firma';
  }

  Map<String, dynamic> _auth() => {
        'access_token': _jwt(),
        'token_type': 'bearer',
        'expires_in': 3600,
        'refresh_token': 'refresh-falso',
        'user': {
          'id': 'uuid-dueno',
          'email': 'jctr0602@ironbody.gym',
          'aud': 'authenticated',
          'app_metadata': {'telegram_id': 0},
          'user_metadata': <String, dynamic>{},
        },
      };

  Future<void> _atender(HttpRequest req) async {
    final path = req.uri.path;
    await utf8.decoder.bind(req).join();
    try {
      if (path == '/auth/v1/token') {
        // Entrada Y refresco: ambos sanos. La muerte de la
        // sesión la dicta el 401 del reintento, no el refresco.
        return _responder(req, 200, _auth());
      }
      if (req.method == 'POST' && path == '/rest/v1/sync_ops') {
        postsOps++;
        return _responder(req, 401, {
          'code': '401',
          'message': 'JWT expired',
        });
      }
      if (req.method == 'GET' && path == '/rest/v1/sync_estado') {
        return _responder(req, 200, [
          {
            'id': 1,
            'server_seq': 500,
            'ajustes': <String, dynamic>{},
            'usuarios': <dynamic>[],
            'actividad': <dynamic>[],
          }
        ]);
      }
      if (req.method == 'GET') return _responder(req, 200, '[]');
      if (req.method == 'POST') return _responder(req, 201, '[]');
      return _responder(req, 204, '');
    } catch (e) {
      return _responder(req, 500, {'error': '$e'});
    }
  }
}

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
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, '$_dbA08$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final servidor = _ServidorFalso();
  final engine = SyncEngine.instance;

  group('A-08 · conductual contra el doble', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = _dbA08;
      await servidor.arrancar();
      HttpOverrides.global = _RedirigirSupabase(servidor.puerto);
      await Supabase.initialize(
          url: AppConfig.supabaseUrl,
          publishableKey: 'dummy',
          authOptions:
              const FlutterAuthClientOptions(autoRefreshToken: false));
    });

    tearDownAll(() async {
      await servidor.cerrar();
      HttpOverrides.global = null;
      LocalDb.nombreArchivoDbForzado = null;
    });

    setUp(() async {
      engine.cancelarBarridosDiferidosParaTest();
      await _bdVacia();
      // La pieza anterior pudo retirar la sesión: re-entrar.
      await Supabase.instance.client.auth.signInWithPassword(
        email: 'jctr0602@ironbody.gym',
        password: 'clave-falsa-de-test',
      );
      expect(AuthService().loggedIn, isTrue);
      servidor.postsOps = 0;
    });

    tearDown(() {
      engine.cancelarBarridosDiferidosParaTest();
    });

    test('la SessionExpired que vuela en el alcance retira '
        'la sesión y persiste sesion_invalida/sesion', () async {
      final db = await LocalDb.instance.db;
      await db.insert('ops_queue', {
        'op_uuid': _uuidOp,
        'tipo': 'eliminar_cliente',
        'payload': jsonEncode({'cliente_id': 7}),
        'estado': 'pendiente',
        'creada_ts': '2026-11-24T20:00:00-05:00',
      });

      final res = await engine.sincronizarScopeDetallado('clientes');

      expect(servidor.postsOps, greaterThanOrEqualTo(2),
          reason: 'el escenario exige intento + reintento '
              'tras el refresco (la muerte la dicta el 401 '
              'del reintento)');
      expect(res.corrio, isTrue);
      expect(res.error, isTrue,
          reason: 'el alcance con la sesión muerta no puede '
              'cerrar como éxito');
      expect(await LocalDb.instance.getMeta('last_sync_error'),
          'sesion_invalida',
          reason: 'el registro persistido debe decir sesión, '
              'no el código genérico del catch');
      expect(
          await LocalDb.instance.getMeta('last_sync_error_pierna'),
          'sesion');
      // _sesionVencida es encadenada sin await: dar tiempo a
      // que retire la sesión local.
      var retirada = false;
      for (var i = 0; i < 30 && !retirada; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        retirada = !AuthService().loggedIn;
      }
      expect(retirada, isTrue,
          reason: 'la sesión local sigue viva: nadie llamó a '
              '_sesionVencida() en la vía del alcance');
    }, timeout: const Timeout(Duration(seconds: 120)));
  });

  group('A-08 · contrato de fuente', () {
    test('sincronizarScopeDetallado captura SessionExpired '
        'antes del catch genérico y espeja a run()', () {
      final sync = File('lib/sync.dart').readAsStringSync();
      final i = sync.indexOf('sincronizarScopeDetallado(');
      expect(i, isNonNegative);
      final cuerpo = sync.substring(i, i + 14000);
      final iLock = cuerpo.indexOf('} on _CicloSinLock {');
      final iSesion = cuerpo.indexOf('} on SessionExpired {');
      final iCatch = cuerpo.indexOf('} catch (e) {', iSesion);
      expect(iLock, isNonNegative);
      expect(iSesion, greaterThan(iLock),
          reason: 'la rama de sesión no está entre el lock y '
              'el catch genérico');
      expect(iCatch, greaterThan(iSesion));
      final rama = cuerpo.substring(iSesion, iCatch);
      expect(rama, contains('_sesionVencida()'));
      expect(rama, contains("codigo: 'sesion_invalida'"));
      expect(rama, contains("pierna: 'sesion'"));
      // 1.49 (A1-07·a): el veredicto con mensajeSesionInvalida
      // vive ahora en el helper compartido
      // _cerrarCorridaPorSesionMuerta (la rama lo invoca): el
      // contrato se comprueba en la rama Y en el helper.
      expect(rama, contains('_cerrarCorridaPorSesionMuerta'));
      final iHelper = sync.indexOf('_cerrarCorridaPorSesionMuerta(');
      final helper = sync.substring(iHelper, iHelper + 900);
      expect(helper, contains('mensajeSesionInvalida'));
      expect(helper, contains("codigo: 'sesion_invalida'"));
    });
  });
}
