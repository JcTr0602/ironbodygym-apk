/// SYNC-1 A-11 (auditoría Neon 4, CONFIRMADA residual):
/// comprobarManifiestoAhora — la comprobación que invoca
/// la pantalla de Salud — corría A PELO, sin el candado del
/// ciclo. GS-09a ya había envuelto la gemela de Reparar y
/// documentado el riesgo en su propio comentario: solapada
/// con un pull en vuelo, la foto (rid, sseq) puede salir a
/// mitad de página y declarar una divergencia falsa que se
/// «cura» re-descargando la tabla. Ahora corre bajo
/// _conLock(registrarEnDiario: false) y devuelve -1 (el
/// «no concluyente» que Salud ya entiende) si el candado
/// está tomado; y verificarManifiesto ganó la guarda de
/// lock vivo por tabla.
///
/// Conductual contra el doble (la RPC sync_manifiesto
/// responde [] por bucket: todo concluyente, 0 divergentes):
///  - Con un ciclo en vuelo (corriendoParaTest): devuelve
///    -1 y NO sale ni una llamada a la RPC. El código viejo
///    devolvía 0 tras 352 llamadas solapadas.
///  - Libre: devuelve 0 y la RPC sí se llama.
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

const _dbA11 = 'test_corr_sync1_a11.db';
const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

class _ServidorFalso {
  HttpServer? _srv;
  int postsManifiesto = 0;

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
        return _responder(req, 200, _auth());
      }
      if (req.method == 'POST' &&
          path == '/rest/v1/rpc/sync_manifiesto') {
        postsManifiesto++;
        return _responder(req, 200, '[]');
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
      await File(p.join(dir, '$_dbA11$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final servidor = _ServidorFalso();
  final engine = SyncEngine.instance;

  group('A-11 · conductual contra el doble', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = _dbA11;
      await servidor.arrancar();
      HttpOverrides.global = _RedirigirSupabase(servidor.puerto);
      await Supabase.initialize(
          url: AppConfig.supabaseUrl,
          publishableKey: 'dummy',
          authOptions:
              const FlutterAuthClientOptions(autoRefreshToken: false));
      await Supabase.instance.client.auth.signInWithPassword(
        email: 'jctr0602@ironbody.gym',
        password: 'clave-falsa-de-test',
      );
      expect(AuthService().loggedIn, isTrue);
    });

    tearDownAll(() async {
      await servidor.cerrar();
      HttpOverrides.global = null;
      LocalDb.nombreArchivoDbForzado = null;
    });

    setUp(() async {
      engine.cancelarBarridosDiferidosParaTest();
      await _bdVacia();
      servidor.postsManifiesto = 0;
    });

    tearDown(() {
      engine.corriendoParaTest = false;
      engine.cancelarBarridosDiferidosParaTest();
    });

    test('con un ciclo en vuelo: -1 y ni una llamada a la '
        'RPC', () async {
      engine.corriendoParaTest = true;
      final divergentes = await engine.comprobarManifiestoAhora();
      expect(divergentes, -1,
          reason: 'candado tomado = no concluyente, nunca '
              'una foto solapada del manifiesto');
      expect(servidor.postsManifiesto, 0,
          reason: 'la comprobación corrió a pelo: salió a '
              'la red con el ciclo en vuelo');
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('libre: comprueba de verdad (0 divergentes, la '
        'RPC se llama)', () async {
      final divergentes = await engine.comprobarManifiestoAhora();
      expect(divergentes, 0);
      expect(servidor.postsManifiesto, greaterThan(100),
          reason: 'la comprobación no salió a la red: el -1 '
              'del candado no debe tapar la vía libre '
              '(44 tablas × 8 buckets = 352 llamadas)');
    }, timeout: const Timeout(Duration(seconds: 120)));
  });

  group('A-11 · contrato de fuente', () {
    test('Ahora va bajo _conLock sin diario y el bucle de '
        'verificarManifiesto guarda el lock por tabla', () {
      final sync = File('lib/sync.dart').readAsStringSync();
      // G-INT-15 re-ancla esta pata: el cuerpo vive en el
      // ayudante único _comprobarManifiestoBajoCandado y
      // AMBAS vías (Ahora y ParaReparar) delegan en él —
      // el contrato (candado, sin diario, captura de
      // _CicloSinLock) se verifica sobre el ayudante.
      final i = sync
          .indexOf('Future<int> _comprobarManifiestoBajoCandado(');
      expect(i, isNonNegative);
      final cuerpoAhora = sync.substring(i, i + 1600);
      expect(cuerpoAhora, contains('_conLock('));
      expect(cuerpoAhora, contains('registrarEnDiario: false'));
      expect(cuerpoAhora, contains('on _CicloSinLock'));
      expect(
          sync,
          contains("comprobarManifiestoAhora() =>\n"
              "      _comprobarManifiestoBajoCandado("
              "'salud_manifiesto_difiere')"));
      expect(
          sync,
          contains('comprobarManifiestoParaReparar() =>\n'
              "      _comprobarManifiestoBajoCandado("
              "'reparar_manifiesto_difiere')"));

      final j = sync.indexOf('Future<int> verificarManifiesto(');
      expect(j, isNonNegative);
      final cuerpoVerif = sync.substring(j, j + 7000);
      final iGuarda = cuerpoVerif.indexOf('_exigirLockVivo();');
      expect(iGuarda, isNonNegative,
          reason: 'el bucle de tablas no guarda el lock vivo');
      expect(iGuarda,
          lessThan(cuerpoVerif.indexOf('_verificarTablaManifiesto(')),
          reason: 'la guarda debe ir por tabla, antes de '
              'verificar cada una');
    });
  });
}
