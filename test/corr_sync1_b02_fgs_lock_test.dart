/// SYNC-1 B-02 (auditoría Neon 4, CONFIRMADA CRÍTICA): el
/// choque con el Foreground Service tenía dos caras.
///
///  Pata 1: _doPush saltaba el drenado de fotos_cola si el
///  FGS estaba vivo y el ciclo no era el suyo — el
///  servicio puede estar vivo SIN drenar (reposo entre
///  ciclos) y las fotos esperaban a nadie. La pieza retiró
///  la guarda (procesarCola trabaja con lease por fila),
///  pero la integración INT-CORR-G la RESTAURÓ por
///  adjudicación: el guión de campo yunque_campo_g2_red
///  (que pasa en la base) cae sin ella — la foto compite
///  dentro del push que confirma su cobro padre y la
///  confirmación post-push pierde su barrido. El contrato
///  de fuente de abajo fija la guarda restaurada; el
///  objetivo de la pata espera una señal real de «FGS
///  drenando». La pata 2 sí quedó integrada tal cual.
///
///  Pata 2 (conductual): la espera de run(forzar: true)
///  solo miraba _running, una bandera EN RAM de este
///  isolate: con el ciclo corriendo en el isolate del FGS,
///  «Sincronizar ahora» entraba directo a _conLock,
///  rebotaba «en curso» y moría, aunque el otro ciclo
///  soltara a los dos segundos. Ahora la espera mira
///  también la meta sync_lock de SQLite (sonda de solo
///  lectura con la vigencia de adquirirSyncLock).
///  Escenificación: el test toma el lock de SQLite como
///  «el otro isolate», lanza run(forzar: true) y verifica
///  que a los 3 s SIGUE ESPERANDO (el código viejo ya
///  había devuelto noCorrio); al soltar el lock, el run
///  entra y completa contra el doble.
library;

import 'dart:async';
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

const _dbB02 = 'test_corr_sync1_b02.db';
const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

class _ServidorFalso {
  HttpServer? _srv;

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
        return _responder(req, 200, '[]');
      }
      if (req.method == 'GET' && path == '/rest/v1/sync_estado') {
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
        final gt = req.uri.queryParameters['sync_seq'] ?? '';
        final desde = int.tryParse(gt.replaceAll('gt.', '')) ?? 0;
        return _responder(req, 200, desde < 10
            ? [
                {
                  'id': 1,
                  'sync_seq': 10,
                  'data': {
                    'id': 1,
                    'nombre': 'Cliente Espera',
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
      await File(p.join(dir, '$_dbB02$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final servidor = _ServidorFalso();
  final engine = SyncEngine.instance;

  group('B-02 pata 2 · conductual contra el doble', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = _dbB02;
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
    });

    tearDown(() {
      engine.cancelarBarridosDiferidosParaTest();
    });

    test('run(forzar) espera al lock de SQLite del «otro '
        'isolate» y entra al soltarlo', () async {
      // El «otro isolate» (el FGS) tiene el lock de SQLite.
      final owner = await LocalDb.instance.adquirirSyncLock();
      expect(owner, isNotNull);

      var termino = false;
      SyncResultado? res;
      final futuro = engine.run(forzar: true).then((r) {
        termino = true;
        res = r;
      });

      // A los 3 s el run debe SEGUIR esperando: el código
      // viejo (solo _running en RAM) ya habría rebotado
      // con noCorrio mucho antes de este punto.
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(termino, isFalse,
          reason: 'run(forzar) rebotó sin esperar al lock '
              'de SQLite: el gesto manual muere contra el '
              'ciclo del Foreground Service');

      // El «otro isolate» termina y suelta: el run entra.
      await LocalDb.instance.liberarSyncLock(owner!);
      await futuro.timeout(const Duration(seconds: 120));
      expect(termino, isTrue);
      expect(res!.corrio, isTrue,
          reason: 'motivo=${res!.motivoNoCorrio}');
    }, timeout: const Timeout(Duration(seconds: 240)));
  });

  group('B-02 · contrato de fuente', () {
    final sync = File('lib/sync.dart').readAsStringSync();

    test('el drenado de fotos conserva la guarda del FGS '
        '(adjudicación INT-CORR-G)', () {
      // La pata 1 de B-02 retiró esta guarda; la integración
      // la restauró: sin ella, el guión de campo
      // yunque_campo_g2_red cae (la foto compite dentro del
      // push que confirma su cobro padre y la confirmación
      // post-push pierde su barrido). Este contrato fija la
      // decisión hasta que exista una señal real de «FGS
      // drenando» que distinga reposo de trabajo.
      expect(sync, contains('isRunningService'),
          reason: 'la guarda del FGS salió de _doPush sin '
              'sustituirla: ver adjudicación INT-CORR-G');
      expect(sync, contains('fgCorriendo'));
      final i = sync.indexOf('fotosSubidas = await FotosColaService');
      expect(i, isNonNegative);
      final antes = sync.substring(i - 2500, i);
      expect(antes,
          contains('if (!abortadoPush && (!fgCorriendo || desdeForeground)) {'),
          reason: 'la condición del drenado ya no es la '
              'de la guarda restaurada');
    });

    test('la espera de run(forzar) sonda el lock de SQLite',
        () {
      final i = sync.indexOf('Future<SyncResultado> run({');
      expect(i, isNonNegative);
      final cuerpo = sync.substring(i, i + 9000);
      expect(cuerpo,
          contains('(_running || await _syncLockOcupadoPorOtro())'));
      expect(sync, contains('Future<bool> _syncLockOcupadoPorOtro()'));
      expect(sync, contains('LocalDb.syncLockTimeoutMs'),
          reason: 'la sonda debe usar la misma vigencia '
              'que adquirirSyncLock');
    });
  });
}
