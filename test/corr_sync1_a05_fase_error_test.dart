/// SYNC-1 A-05 (auditoría Neon 4, CONFIRMADA en sus tres
/// patas):
///  (a) La rama errPush de run() RE-traducía un mensaje ya
///      humano en vez de emitir el ErrorSync clasificado.
///  (b) Su `return` temprano saltaba la cola común (idle con
///      resumen, pull protegido, refresco sin-escritura).
///  (c) _avisarSyncExitoso corría DENTRO de _conLock: el
///      gancho de main (conversiones + copia automática)
///      tomaba el candado de BD contra el ciclo que aún lo
///      retenía — la copia en frío lo prohíbe en su propia
///      documentación.
///
/// Conductual (pata c, contra el doble de fluidez): en un
/// push limpio, el gancho onSyncExitoso anota el valor de la
/// meta sync_lock EN EL MOMENTO de correr. Con el arreglo,
/// el aviso se difiere y el gancho corre con el candado YA
/// liberado (la meta no existe); sin él, corre dentro del
/// ciclo y la meta trae «timestamp:owner». El gancho sigue
/// sonando exactamente una vez.
///
/// Contrato de fuente (patas a y b + el cableado de c): la
/// rama emite errPushSync antes de traducir, no contiene
/// return antes de la rama errPull y deja ver el error 2 s;
/// el finally de _conLock dispara el aviso pendiente tras
/// consumir el push pendiente.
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

const _dbA05 = 'test_corr_sync1_a05.db';
const _uuidOp = 'a5000000-0000-4000-8000-000000000001';
const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

class _ServidorFalso {
  HttpServer? _srv;
  final Map<String, DateTime> opsEnServidor = {};

  int get puerto => _srv!.port;

  Future<void> arrancar() async {
    _srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _srv!.listen(_atender);
  }

  Future<void> cerrar() async => _srv?.close(force: true);

  void reiniciar() => opsEnServidor.clear();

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
        final args = jsonDecode(cuerpo) as Map;
        final uuids = (args['p_uuids'] as List).map((e) => '$e').toList();
        return _responder(req, 200, [
          for (final u in uuids)
            if (opsEnServidor.containsKey(u))
              {
                'op_uuid': u,
                'estado': 'aplicada',
                'resultado': {'ok': true},
                'error': null,
              }
        ]);
      }
      if (req.method == 'POST' && path == '/rest/v1/sync_ops') {
        final lista = jsonDecode(cuerpo) as List;
        final ahora = DateTime.now();
        for (final r in lista) {
          opsEnServidor['${(r as Map)['op_uuid']}'] = ahora;
        }
        return _responder(req, 201, '[]');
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
      await File(p.join(dir, '$_dbA05$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final servidor = _ServidorFalso();
  final engine = SyncEngine.instance;

  group('A-05 · conductual (pata c)', () {
    var llamadasGancho = 0;
    String? lockVistoPorElGancho = 'sin-llamar';

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = _dbA05;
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
      engine.onSyncExitoso = () async {
        llamadasGancho++;
        // La foto del candado EN EL MOMENTO del gancho: es
        // exactamente lo que la copia automática se encuentra
        // al nacer (su candado de BD compite con esta meta).
        lockVistoPorElGancho =
            await LocalDb.instance.getMeta('sync_lock');
      };
    });

    tearDownAll(() async {
      engine.onSyncExitoso = null;
      await servidor.cerrar();
      HttpOverrides.global = null;
      LocalDb.nombreArchivoDbForzado = null;
    });

    setUp(() async {
      servidor.reiniciar();
      llamadasGancho = 0;
      lockVistoPorElGancho = 'sin-llamar';
      engine.cancelarBarridosDiferidosParaTest();
      await _bdVacia();
    });

    tearDown(() {
      engine.cancelarBarridosDiferidosParaTest();
    });

    test('el gancho de éxito corre con el sync_lock YA '
        'liberado, y suena una sola vez', () async {
      final db = await LocalDb.instance.db;
      await db.insert('ops_queue', {
        'op_uuid': _uuidOp,
        'tipo': 'confirmar_entrega',
        'payload': jsonEncode({'cliente_id': 7}),
        'estado': 'pendiente',
        'creada_ts': '2026-11-24T20:00:00-05:00',
      });
      await LocalDb.instance.setMeta('server_seq', '500');

      final res = await engine.push();
      expect(res.corrio, isTrue, reason: 'motivo=${res.motivoNoCorrio}');
      // El disparo del finally es síncrono al soltar; el
      // cuerpo del gancho (async) puede terminar un tick
      // después de que push() vuelve.
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(llamadasGancho, 1,
          reason: 'el gancho de éxito suena exactamente una '
              'vez por ciclo limpio');
      expect(lockVistoPorElGancho, isNull,
          reason: 'el gancho corrió con el sync_lock aún '
              'retenido por el ciclo (meta presente): la copia '
              'automática nacería compitiendo contra él');
    }, timeout: const Timeout(Duration(seconds: 120)));
  });

  group('A-05 · contrato de fuente (patas a y b)', () {
    final sync = File('lib/sync.dart').readAsStringSync();

    test('la rama errPush emite el ErrorSync clasificado y '
        'cae a la cola común sin return', () {
      final iRama = sync.indexOf('} else if (errPush != null) {');
      expect(iRama, isNonNegative);
      final iSiguiente = sync.indexOf('} else if (errPull != null) {');
      expect(iSiguiente, greaterThan(iRama));
      final rama = sync.substring(iRama, iSiguiente);
      // (a) el clasificado manda; la traducción es respaldo.
      final iClasificado = rama.indexOf('errPushSync ??');
      final iTraduccion = rama.indexOf('traducirErrorSync(errPush');
      expect(iClasificado, isNonNegative,
          reason: 'la rama ya no emite el error clasificado');
      expect(iTraduccion, greaterThan(iClasificado),
          reason: 'la traducción debe quedar de respaldo, '
              'detrás del clasificado');
      // (b) sin return y con la espera de visibilidad del
      // catch genérico: la cola común corre tras la rama.
      expect(rama.contains('return;'), isFalse,
          reason: 'la rama errPush volvió a salir por return: '
              'la cola común (idle + pull protegido + '
              'refresco) queda saltada');
      expect(rama,
          contains('Future.delayed(const Duration(seconds: 2))'));
    });

    test('el aviso de éxito se difiere dentro del ciclo y '
        'el finally lo dispara tras liberar', () {
      final iAviso = sync.indexOf('void _avisarSyncExitoso()');
      expect(iAviso, isNonNegative);
      final aviso = sync.substring(iAviso, iAviso + 700);
      expect(aviso, contains('if (_running)'));
      expect(aviso,
          contains('_avisoExitoPendienteAlSoltar = true'));
      final iConsumir =
          sync.indexOf('_consumirPushPendienteTrasLock();');
      final iDisparar =
          sync.indexOf('_dispararAvisoExitoPendiente();');
      expect(iConsumir, isNonNegative);
      expect(iDisparar, greaterThan(iConsumir),
          reason: 'el disparo del aviso pendiente no está en '
              'el finally, tras liberar el candado');
    });
  });
}
