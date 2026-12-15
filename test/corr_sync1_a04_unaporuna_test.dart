/// SYNC-1 A-04 (auditoría Neon 4, CONFIRMADA): el fallback
/// _uploadUnaPorUna tenía tres huecos frente a los otros dos
/// caminos de fallo (lote y barrido):
///  1. Su rama de rechazo 4xx NO pedía el pull protegido
///     (_tiposMutacionClienteExistente) ni la re-descarga
///     forzada (_tiposMutacionClienteRedescargaForzada): el
///     cambio optimista sobre un cliente existente quedaba
///     pintado en el espejo para siempre.
///  2. Sin _exigirLockVivo por op: con el lock perdido a
///     mitad del fallback, seguía marcando ops fuera de ciclo.
///  3. Sin corte de manifiesto: quemaba el presupuesto op a
///     op aunque el ciclo ya lo hubiera agotado.
///
/// Conductual (servidor falso, patrón fluidez_e2): el POST en
/// lote y el individual responden 400 de negocio (sin 23514)
/// para una op 'eliminar_cliente' (está en AMBOS conjuntos):
/// la op cae 'rechazada' y — solo con el arreglo — el push
/// cierra con el pull protegido (GET a sync_clientes DESPUÉS
/// del POST individual) que pisa el espejo.
///
/// Contrato de fuente: las guardas de lock/corte viven en la
/// cabecera del bucle y las dos banderas se piden ANTES del
/// marcado terminal en la rama de rechazo.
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

const _dbA04 = 'test_corr_sync1_a04.db';
const _uuidOp = 'a4000000-0000-4000-8000-000000000001';
const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

class _ServidorFalso {
  HttpServer? _srv;
  final List<String> eventos = [];

  int get puerto => _srv!.port;

  Future<void> arrancar() async {
    _srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _srv!.listen(_atender);
  }

  Future<void> cerrar() async => _srv?.close(force: true);

  void reiniciar() => eventos.clear();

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
        eventos.add('batch');
        return _responder(req, 200, <dynamic>[]);
      }
      if (req.method == 'POST' && path == '/rest/v1/sync_ops') {
        // El cuerpo en lote es una LISTA; el individual, un
        // MAPA: así se distinguen en el registro de eventos.
        final esIndividual = cuerpo.trimLeft().startsWith('{');
        eventos.add(esIndividual ? 'post1' : 'postLote');
        // 400 de negocio sin '23514': ni auth ni CHECK —
        // decisión 'rechazada' de decisionAnte4xxPush.
        return _responder(req, 400, {
          'code': '22023',
          'message': 'boom de negocio del doble',
        });
      }
      if (req.method == 'GET' && path == '/rest/v1/sync_estado') {
        eventos.add('get: sync_estado');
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
      if (req.method == 'GET') {
        eventos.add('get: $path');
        return _responder(req, 200, '[]');
      }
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
      await File(p.join(dir, '$_dbA04$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final servidor = _ServidorFalso();

  group('A-04 · conductual contra el doble', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = _dbA04;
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
      servidor.reiniciar();
      SyncEngine.instance.cancelarBarridosDiferidosParaTest();
      SyncEngine.instance.limpiarPullProtegidoParaTest();
      await _bdVacia();
    });

    tearDown(() {
      SyncEngine.instance.cancelarBarridosDiferidosParaTest();
    });

    test('rechazo 4xx en el fallback de una mutación de '
        'cliente existente ⇒ op rechazada Y pull protegido '
        'de fin de push', () async {
      final db = await LocalDb.instance.db;
      await db.insert('ops_queue', {
        'op_uuid': _uuidOp,
        'tipo': 'eliminar_cliente',
        'payload': jsonEncode({'cliente_id': 7}),
        'estado': 'pendiente',
        'creada_ts': '2026-11-24T20:00:00-05:00',
      });

      final res = await SyncEngine.instance.push();
      expect(res.corrio, isTrue, reason: 'motivo=${res.motivoNoCorrio}');

      final filas = await db.query('ops_queue',
          columns: ['estado'],
          where: 'op_uuid = ?',
          whereArgs: [_uuidOp]);
      expect(filas.first['estado'], 'rechazada',
          reason: 'el 4xx de negocio marca la op rechazada');

      // El fallback SÍ corrió (lote 400 → individual 400)…
      final iPost1 = servidor.eventos.indexOf('post1');
      expect(iPost1, greaterThanOrEqualTo(0),
          reason: 'eventos=${servidor.eventos}');
      // …y DESPUÉS del POST individual corrió el pull
      // protegido: GET a la tabla de clientes. Sin el
      // arreglo, push() no baja nada y el espejo conserva
      // el cambio optimista para siempre.
      final trasFallback = servidor.eventos.sublist(iPost1 + 1);
      expect(
          trasFallback
              .any((e) => e.startsWith('get:') && e.contains('clientes')),
          isTrue,
          reason: 'sin pull protegido tras el rechazo del '
              'fallback; eventos=${servidor.eventos}');
    }, timeout: const Timeout(Duration(seconds: 120)));
  });

  group('A-04 · contrato de fuente', () {
    final sync = File('lib/sync.dart').readAsStringSync();
    final iFn = sync.indexOf('Future<int> _uploadUnaPorUna(');
    // INTEGRACIÓN 1.48: la ventana crece de 9000 a 12000 —
    // F1C/DIN-DART añadieron código antes del motivo dentro
    // de _uploadUnaPorUna y el corte de 9000 dejaba la rama
    // de rechazo fuera de la ventana (RangeError). Las
    // aserciones y sus distancias relativas no cambian.
    final cuerpo = sync.substring(iFn, iFn + 12000);

    test('la firma recibe el corte del ciclo', () {
      expect(iFn, isNonNegative);
      expect(
          cuerpo,
          contains(
              'Future<int> _uploadUnaPorUna(List<Map<String, dynamic>> lote,\n'
              '      {CorteManifiesto? corte})'));
      expect(
          sync,
          contains(
              'await _uploadUnaPorUna(lote, corte: corte)'));
    });

    test('lock vivo y corte se consultan ANTES del primer POST '
        'del bucle', () {
      final iLock = cuerpo.indexOf('_exigirLockVivo()');
      final iCorte = cuerpo.indexOf('corte.agotado');
      final iPost = cuerpo.indexOf('_postAuth(');
      expect(iLock, isNonNegative);
      expect(iCorte, isNonNegative);
      expect(iPost, isNonNegative);
      expect(iLock, lessThan(iPost));
      expect(iCorte, lessThan(iPost));
      expect(cuerpo, contains("_corteUnaPorUna = 'lock'"));
      expect(cuerpo, contains("_corteUnaPorUna = 'corte'"));
    });

    test('la rama de rechazo pide pull protegido y '
        're-descarga ANTES del marcado terminal', () {
      final iMotivo = cuerpo.indexOf("'El servidor la rechazó (HTTP");
      expect(iMotivo, isNonNegative);
      final rama = cuerpo.substring(iMotivo, iMotivo + 4200);
      // 1.51 (SYNC-OPT-02): el armado migró al setter único
      // durable `_armarPullProtegidoPendiente` — la expectativa
      // sigue a la forma vigente, como en cierres anteriores.
      final iBandera = rama.indexOf('_armarPullProtegidoPendiente(');
      final iRedescarga = rama.indexOf('_marcarRestauracionClientes()');
      final iMarcado = rama.indexOf("markOp(uuid, 'rechazada'");
      expect(iBandera, isNonNegative,
          reason: 'la rama de rechazo del fallback no pide '
              'el pull protegido AT-04');
      expect(iRedescarga, isNonNegative,
          reason: 'la rama de rechazo del fallback no pide '
              'la re-descarga forzada M4A-03');
      expect(iMarcado, isNonNegative);
      expect(iBandera, lessThan(iMarcado));
      expect(iRedescarga, lessThan(iMarcado));
    });
  });
}
