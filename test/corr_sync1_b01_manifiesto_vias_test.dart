/// SYNC-1 B-01 (auditoría Neon 4, CONFIRMADA CRÍTICA): la
/// reconciliación diaria por manifiesto — 44 tablas × 8
/// buckets = 352 POST a la RPC sync_manifiesto — corría
/// DENTRO del candado al cierre de TODO run() completo,
/// también en el arranque (que tiene un presupuesto total
/// de 60 s: lo quemaba entero en hashes mientras el
/// usuario esperaba la primera pantalla) y en la sync
/// manual interactiva (forzar), donde el usuario espera el
/// gesto. La mitigación de app: la diaria solo corre en
/// los run() ordinarios; el arranque y el forzar la saltan
/// (la vía bajo demanda queda en comprobarManifiestoAhora,
/// Salud/Reparar). La RPC agregada única es pieza de
/// servidor y va especificada en el informe, no aquí.
///
/// Conductual contra el doble (RPC con buckets vacíos:
/// todo concluyente): BD fresca = manifiesto debido y
/// cola limpia.
///  - run(esArranque: true): 0 llamadas a la RPC y el día
///    NO se sella.
///  - run(forzar: true): 0 llamadas.
///  - run() ordinario: la diaria SÍ corre (352 llamadas)
///    y sella ultimo_manifiesto con hoy.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _dbB01 = 'test_corr_sync1_b01.db';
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
        // El mapa G2 de secuencias por tabla: sin él la
        // compuerta no salta tablas vacías y sus watermarks
        // no avanzan al server_seq (cicloCompleto jamás
        // cierra con tablas vacías). Mundo coherente: el
        // servidor va por la seq 10 (la del único cliente).
        if (req.uri.queryParameters['select'] == 'tablas_seq') {
          return _responder(req, 200, [
            {
              'tablas_seq': {
                'sync_clientes': 10,
                '__admin_seq_max': 10,
              },
            }
          ]);
        }
        return _responder(req, 200, [
          {
            'id': 1,
            'server_seq': 10,
            'ajustes': <String, dynamic>{},
            'usuarios': <dynamic>[],
            'actividad': <dynamic>[],
          }
        ]);
      }
      if (req.method == 'GET' &&
          path == '/rest/v1/sync_clientes') {
        // Un cliente legible: sin él, cicloCompleto no sella
        // jamás (exige espejo de clientes con filas legibles)
        // y la rama de éxito — donde vive la diaria — no se
        // alcanza en ninguna vía.
        final gt = req.uri.queryParameters['sync_seq'] ?? '';
        final desde = int.tryParse(gt.replaceAll('gt.', '')) ?? 0;
        return _responder(req, 200, desde < 10
            ? [
                {
                  'id': 1,
                  'sync_seq': 10,
                  // PostgREST devuelve el jsonb como OBJETO:
                  // como texto, _prepararFilaMirror descarta
                  // la fila como «sin verificar» y la tabla
                  // queda atascada (lo fija el doble de
                  // actualizacion_135_convergencia_test).
                  'data': {
                    'id': 1,
                    'nombre': 'Cliente Manifiesto',
                    'telefono': '58191577',
                    'estado': 'activo',
                  },
                }
              ]
            : <dynamic>[]);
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
      await File(p.join(dir, '$_dbB01$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final servidor = _ServidorFalso();
  final engine = SyncEngine.instance;

  group('B-01 · conductual contra el doble', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = _dbB01;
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
      engine.cancelarBarridosDiferidosParaTest();
    });

    test('el arranque NO corre la diaria (0 llamadas, día '
        'sin sellar)', () async {
      final res = await engine.run(esArranque: true);
      expect(res.corrio, isTrue, reason: 'motivo=${res.motivoNoCorrio}');
      expect(servidor.postsManifiesto, 0,
          reason: 'el arranque quemó su presupuesto en la '
              'pasada de manifiesto');
      expect(await LocalDb.instance.getMeta('ultimo_manifiesto'),
          isNot(hoyHabanaIso()),
          reason: 'el día quedó sellado sin haber corrido '
              'la diaria en otra vía');
    }, timeout: const Timeout(Duration(seconds: 180)));

    test('la sync manual (forzar) NO corre la diaria',
        () async {
      final res = await engine.run(forzar: true);
      expect(res.corrio, isTrue, reason: 'motivo=${res.motivoNoCorrio}');
      expect(servidor.postsManifiesto, 0,
          reason: 'el gesto manual esperó a la pasada de '
              'manifiesto dentro del candado');
      expect(await LocalDb.instance.getMeta('ultimo_manifiesto'),
          isNot(hoyHabanaIso()));
    }, timeout: const Timeout(Duration(seconds: 180)));

    test('el run() ordinario SÍ corre la diaria y sella '
        'el día', () async {
      final res = await engine.run();
      expect(res.corrio, isTrue, reason: 'motivo=${res.motivoNoCorrio}');
      expect(servidor.postsManifiesto, greaterThan(300),
          reason: 'la diaria desapareció de todas las vías: '
              '44 tablas × 8 buckets = 352 llamadas');
      expect(await LocalDb.instance.getMeta('ultimo_manifiesto'),
          hoyHabanaIso());
    }, timeout: const Timeout(Duration(seconds: 180)));
  });

  group('B-01 · contrato de fuente', () {
    test('la llamada a la diaria en run() va guardada por '
        '!esArranque && !forzar', () {
      final sync = File('lib/sync.dart').readAsStringSync();
      final i = sync.indexOf('await manifiestoDiarioSiToca();');
      expect(i, isNonNegative);
      final antes = sync.substring(i - 400, i);
      expect(antes, contains('if (!esArranque && !forzar)'),
          reason: 'la guarda B-01 desapareció del cierre '
              'de run()');
    });
  });
}
