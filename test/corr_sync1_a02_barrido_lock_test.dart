/// SYNC-1 A-02 (auditoría Neon 4, CONFIRMADA): los barridos
/// diferidos de confirmación (25/65 s tras el push) mutaban
/// la BD FUERA de _conLock: a su hora podía haber un ciclo
/// del temporizador de 2 min a mitad de camino, con dos
/// escritores sin serializar sobre las mismas filas.
///
/// Qué se prueba, con la acción REAL de producción armada
/// por la costura de duraciones cortas
/// (armarBarridosDiferidosConfirmacionParaTest):
///  1. Con un ciclo en curso (_running), el disparo del
///     barrido REBOTA contra el candado: la op 'enviada' no
///     se toca (ese ciclo barre solo al confirmar).
///  2. Con el candado libre, el mismo barrido corre, toma el
///     lock y confirma la op contra el doble.
///
/// El doble reporta la op 'aplicada' en el acto vía la RPC
/// de lote (sin el retardo del puente de fluidez_e2: aquí lo
/// que se mide es el candado, no la cadencia).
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

const _dbA02 = 'test_corr_sync1_a02.db';
const _uuidOp = 'a2000000-0000-4000-8000-000000000001';
const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

class _ServidorFalso {
  HttpServer? _srv;
  int batchLlamadas = 0;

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
            '"email":"jctr0602@ironbody.gym","aud":"authenticated"}')}'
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
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
        },
      };

  Future<void> _atender(HttpRequest req) async {
    final path = req.uri.path;
    final cuerpo = await utf8.decoder.bind(req).join();
    try {
      if (path == '/auth/v1/token') {
        return _responder(req, 200, _auth());
      }
      if (req.method == 'POST' &&
          path == '/rest/v1/rpc/op_aplicada_con_resultado_batch') {
        batchLlamadas++;
        final args = jsonDecode(cuerpo) as Map;
        final uuids = (args['p_uuids'] as List).map((e) => '$e').toList();
        return _responder(req, 200, [
          for (final u in uuids)
            {
              'op_uuid': u,
              'estado': 'aplicada',
              'resultado': {'ok': true},
              'error': null,
            }
        ]);
      }
      if (req.method == 'GET') return _responder(req, 200, '[]');
      return _responder(req, 201, '[]');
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
      await File(p.join(dir, '$_dbA02$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<String?> _estadoOp() async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('ops_queue',
      columns: ['estado'], where: 'op_uuid = ?', whereArgs: [_uuidOp]);
  return rows.isEmpty ? null : rows.first['estado'] as String?;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final servidor = _ServidorFalso();
  final engine = SyncEngine.instance;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = _dbA02;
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
    servidor.batchLlamadas = 0;
    engine.cancelarBarridosDiferidosParaTest();
    engine.corriendoParaTest = false;
    await _bdVacia();
    final db = await LocalDb.instance.db;
    await db.insert('ops_queue', {
      'op_uuid': _uuidOp,
      'tipo': 'confirmar_entrega',
      'payload': jsonEncode({'cliente_id': 7}),
      'estado': 'enviada',
      'creada_ts': '2026-11-24T20:00:00-05:00',
    });
  });

  tearDown(() {
    engine.cancelarBarridosDiferidosParaTest();
    engine.corriendoParaTest = false;
  });

  test('A-02: con un ciclo en curso el barrido diferido '
      'rebota contra el candado; libre, confirma bajo lock',
      () async {
    // Fase 1: «otro ciclo» en curso — el barrido no toca nada.
    engine.corriendoParaTest = true;
    engine.armarBarridosDiferidosConfirmacionParaTest();
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(await _estadoOp(), 'enviada',
        reason: 'el barrido mutó la BD fuera del candado '
            'mientras un ciclo corría');
    expect(servidor.batchLlamadas, 0,
        reason: 'ni siquiera debió consultar al servidor: '
            'el candado manda antes que la red');

    // Fase 2: candado libre — el mismo barrido confirma.
    engine.corriendoParaTest = false;
    engine.armarBarridosDiferidosConfirmacionParaTest();
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(await _estadoOp(), 'aplicada',
        reason: 'con el candado libre el barrido diferido '
            'sigue confirmando (su función no se pierde)');
    expect(servidor.batchLlamadas, greaterThan(0));
  }, timeout: const Timeout(Duration(seconds: 120)));
}
