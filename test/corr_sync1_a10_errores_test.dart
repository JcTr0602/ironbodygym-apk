/// SYNC-1 A-10 (auditoría Neon 4, CONFIRMADA con una
/// precisión de adjudicación): la clasificación de errores
/// mentía en dos sitios y push() no persistía en su vía de
/// propagación.
///
///  1. Una FormatException de jsonDecode (el servidor
///     RESPONDIÓ con un cuerpo corrupto) caía en el bloque
///     de red y salía como 'sin_conexion' con el mensaje
///     «No hay conexión a internet». Ahora tiene su rama:
///     'respuesta_invalida', transitoria, datos a salvo.
///     PRECISIÓN: la FormatException genérica NO sale del
///     bloque de red — GS-08 fijó «invalid port» (portal
///     cautivo, fallo al construir la petición) como red, y
///     ese veredicto sigue en pie; la rama nueva solo caza
///     las firmas de decodificación JSON.
///  2. El HTTP 400 no tenía rama en el bloque por código y
///     caía a 'desconocido': ahora es 'validacion_negocio',
///     como el 422.
///  3. push(): _doPush solo estaba envuelto en
///     on _CicloSinLock; una SessionExpired (o un fallo
///     genérico) se propagaba al llamador — deliberado,
///     WorkManager reintenta — pero _persistirErrorCorrida
///     nunca corría en esa vía y el registro quedaba mudo.
///     Ahora persiste (sesion_invalida/sesion o el código
///     descrito con pierna 'subida') y RELANZA igual.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/errores_sync.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _dbA10 = 'test_corr_sync1_a10.db';
const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';
const _uuidOp = 'a10-op-sesion-0001';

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
      await File(p.join(dir, '$_dbA10$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('A-10 · clasificación (unitaria pura)', () {
    test('la respuesta JSON corrupta es respuesta_invalida, '
        'no «sin conexión»', () {
      final ec = traducirErrorSync(
          const FormatException('Unexpected character (at character 5)'));
      expect(ec.codigo, 'respuesta_invalida');
      expect(ec.tipo, TipoErrorSync.transitorio);
      expect(ec.datosGuardadosLocalmente, isTrue);
      expect(ec.mensaje, isNot(contains('conexión a internet')),
          reason: 'el mensaje ya no miente: el servidor SÍ '
              'respondió, con un cuerpo ilegible');
      expect(esCodigoErrorSync('respuesta_invalida'), isTrue,
          reason: 'el código nuevo debe estar registrado o '
              'se tratará como legado');
    });

    test('control GS-08: «invalid port» sigue siendo red', () {
      final ec = traducirErrorSync(
          Exception('FormatException: invalid port'));
      expect(ec.codigo, 'sin_conexion',
          reason: 'el fallo al CONSTRUIR la petición (portal '
              'cautivo) es transporte: GS-08 sigue en pie');
    });

    test('el HTTP 400 es validación de negocio, no '
        '«desconocido»', () {
      final ec = traducirErrorSync('{}', httpStatus: 400);
      expect(ec.codigo, 'validacion_negocio');
      expect(ec.tipo, TipoErrorSync.validacion);
    });

    test('controles: 422 validación, 500 servidor caído, '
        '404 no encontrado', () {
      expect(traducirErrorSync('{}', httpStatus: 422).codigo,
          'validacion_negocio');
      expect(traducirErrorSync('{}', httpStatus: 500).codigo,
          'servidor_caido');
      expect(traducirErrorSync('{}', httpStatus: 404).codigo,
          'no_encontrado');
    });
  });

  group('A-10 · push() persiste antes de propagar', () {
    final servidor = _ServidorFalso();
    final engine = SyncEngine.instance;

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = _dbA10;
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

    test('la SessionExpired del push se propaga COMO ANTES '
        'pero deja sesion_invalida/sesion persistido', () async {
      final db = await LocalDb.instance.db;
      await db.insert('ops_queue', {
        'op_uuid': _uuidOp,
        'tipo': 'eliminar_cliente',
        'payload': jsonEncode({'cliente_id': 7}),
        'estado': 'pendiente',
        'creada_ts': '2026-11-24T20:00:00-05:00',
      });

      Object? propagado;
      try {
        await engine.push();
      } catch (e) {
        propagado = e;
      }
      expect(propagado, isA<SessionExpired>(),
          reason: 'la propagación al llamador se conserva '
              '(WorkManager reintenta sobre ella)');
      expect(servidor.postsOps, greaterThanOrEqualTo(2));
      expect(await LocalDb.instance.getMeta('last_sync_error'),
          'sesion_invalida',
          reason: 'antes de relanzar, la vía del push ya '
              'persistió el error de la corrida');
      expect(
          await LocalDb.instance.getMeta('last_sync_error_pierna'),
          'sesion');
    }, timeout: const Timeout(Duration(seconds: 120)));
  });

  group('A-10 · contrato de fuente', () {
    test('push() envuelve _doPush con persistir+relanzar en '
        'sesión y en genérico', () {
      final sync = File('lib/sync.dart').readAsStringSync();
      final i = sync.indexOf('Future<SyncResultado> push({');
      expect(i, isNonNegative);
      final cuerpo = sync.substring(i, i + 9000);
      final iSesion = cuerpo.indexOf('} on SessionExpired {');
      expect(iSesion, isNonNegative,
          reason: 'push() sigue sin rama de sesión sobre '
              '_doPush');
      final iCatch = cuerpo.indexOf('} catch (e) {', iSesion);
      expect(iCatch, greaterThan(iSesion));
      final ramaSesion = cuerpo.substring(iSesion, iCatch);
      expect(ramaSesion, contains("codigo: 'sesion_invalida'"));
      expect(ramaSesion, contains("pierna: 'sesion'"));
      expect(ramaSesion, contains('rethrow'));
      final ramaCatch =
          cuerpo.substring(iCatch, iCatch + 700);
      expect(ramaCatch, contains("pierna: 'subida'"));
      expect(ramaCatch, contains('rethrow'));
    });
  });
}
