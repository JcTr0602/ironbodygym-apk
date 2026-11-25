/// 1.39 (Fluidez E-1, adjudicación Neon F-G1): el Paso 1 de
/// `_uploadOps` no verifica ops nunca enviadas.
///
/// Contrato:
/// - La selección pura (uuidsVerificacionPaso1) deja fuera a la
///   op sin historia (intentos == 0 y enviada_ts == null),
///   incluye a la que ya salió o falló (intentos > 0 o
///   enviada_ts != null) y SIEMPRE incluye a las candidatas al
///   destrabe F-10.
/// - Camino real (doble en proceso, patrón de
///   actualizacion_135_convergencia_test): en un push con una
///   op nueva, una con historia y una 'enviada' atascada que el
///   servidor ya aplicó, la primera llamada a la RPC de
///   verificación pregunta SOLO por las dos últimas; la nueva
///   sube por su POST idempotente y confirma; la atascada se
///   resuelve desde la verificación SIN degradarse ni
///   re-subirse (la guarda F-10 intacta con E-1 dentro).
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

const _dbFluidez = 'test_fluidez_e1.db';
const _uuidNueva = 'fl000000-0000-4000-8000-000000000001';
const _uuidHistoria = 'fl000000-0000-4000-8000-000000000002';
const _uuidAtascada = 'fl000000-0000-4000-8000-000000000003';

/// Doble de Supabase (PostgREST + Auth) en proceso. Registra los
/// eventos de red en orden: 'batch:[uuids]' por cada llamada a
/// la RPC de verificación y 'post:[uuids]' por cada POST a
/// sync_ops. Las ops recibidas por POST quedan «aplicadas» para
/// la RPC (el puente del doble aplica al instante).
class _ServidorFalso {
  HttpServer? _srv;
  final Set<String> opsEnServidor = {};
  final List<String> eventos = [];

  int get puerto => _srv!.port;

  Future<void> arrancar() async {
    _srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _srv!.listen(_atender);
  }

  Future<void> cerrar() async => _srv?.close(force: true);

  void reiniciar() {
    opsEnServidor.clear();
    eventos.clear();
  }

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
        final uuids = (args['p_uuids'] as List)
            .map((e) => '$e')
            .toList();
        eventos.add('batch:$uuids');
        return _responder(req, 200, [
          for (final u in uuids)
            if (opsEnServidor.contains(u))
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
        final uuids = <String>[];
        for (final r in lista) {
          final fila = (r as Map).cast<String, dynamic>();
          uuids.add('${fila['op_uuid']}');
          opsEnServidor.add('${fila['op_uuid']}');
        }
        eventos.add('post:$uuids');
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

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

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
  Future<HttpClientRequest> delete(
          String host, int port, String path) =>
      _interno.delete(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => _interno.deleteUrl(_u(url));
  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      _interno.head(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> headUrl(Uri url) => _interno.headUrl(_u(url));
  @override
  Future<HttpClientRequest> patch(
          String host, int port, String path) =>
      _interno.patch(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) => _interno.patchUrl(_u(url));
}

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, '$_dbFluidez$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<void> _insertarOp({
  required String uuid,
  required String estado,
  int intentos = 0,
  String? enviadaTs,
}) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'confirmar_entrega',
    'payload': jsonEncode({'cliente_id': 7}),
    'estado': estado,
    'intentos': intentos,
    'enviada_ts': enviadaTs,
    'creada_ts': '2026-11-24T20:00:00-05:00',
  });
}

Future<String?> _estadoDe(String uuid) async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('ops_queue',
      columns: ['estado'], where: 'op_uuid = ?', whereArgs: [uuid]);
  return rows.isEmpty ? null : rows.first['estado'] as String?;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final servidor = _ServidorFalso();

  group('E-1 · selección pura del Paso 1', () {
    Map<String, dynamic> op(String uuid,
            {int intentos = 0, String? enviadaTs}) =>
        {
          'op_uuid': uuid,
          'intentos': intentos,
          'enviada_ts': enviadaTs,
        };

    test('la op nunca enviada queda fuera', () {
      expect(
          SyncEngine.uuidsVerificacionPaso1([op('nueva')], const []),
          isEmpty);
      expect(SyncEngine.opEntraEnVerificacionPaso1(op('nueva')),
          isFalse);
    });

    test('la op con intentos o con marca de enviada entra', () {
      expect(
          SyncEngine.opEntraEnVerificacionPaso1(
              op('con-intentos', intentos: 1)),
          isTrue);
      expect(
          SyncEngine.opEntraEnVerificacionPaso1(op('con-marca',
              enviadaTs: '2026-11-24T20:00:00-05:00')),
          isTrue);
    });

    test('la candidata F-10 entra SIEMPRE, aunque no tenga '
        'historia en la fila', () {
      // Las candidatas llegan por su propio cauce (ops en
      // 'enviada'); la selección no las filtra jamás.
      expect(
          SyncEngine.uuidsVerificacionPaso1(
              [op('nueva')], [op('candidata')]),
          ['candidata']);
    });

    test('mezcla: orden ops-con-historia y luego candidatas', () {
      expect(
          SyncEngine.uuidsVerificacionPaso1([
            op('nueva'),
            op('historia', intentos: 3),
          ], [
            op('cand-1'),
            op('cand-2'),
          ]),
          ['historia', 'cand-1', 'cand-2']);
    });
  });

  group('E-1 · camino real de push contra el doble', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = _dbFluidez;
      await servidor.arrancar();
      HttpOverrides.global = _RedirigirSupabase(servidor.puerto);
      await Supabase.initialize(
          url: AppConfig.supabaseUrl, publishableKey: 'dummy');
      await Supabase.instance.client.auth.signInWithPassword(
        email: 'jctr0602@ironbody.gym',
        password: 'clave-falsa-de-test',
      );
      expect(AuthService().loggedIn, isTrue);
    });

    tearDownAll(() async {
      await servidor.cerrar();
      HttpOverrides.global = null;
    });

    setUp(() async {
      servidor.reiniciar();
      await _bdVacia();
    });

    test('el Paso 1 no pregunta por la op nueva; la atascada '
        'se resuelve sin re-subirse; la nueva sube y confirma',
        () async {
      // La atascada YA está aplicada en el servidor (el doble
      // la conoce antes del push).
      servidor.opsEnServidor.add(_uuidAtascada);
      await _insertarOp(uuid: _uuidNueva, estado: 'pendiente');
      await _insertarOp(
          uuid: _uuidHistoria, estado: 'pendiente', intentos: 2);
      await _insertarOp(
        uuid: _uuidAtascada,
        estado: 'enviada',
        intentos: 1,
        enviadaTs: isoHabana(
            ahoraHabana().subtract(const Duration(minutes: 10))),
      );

      final res = await SyncEngine.instance.push();
      expect(res.corrio, isTrue, reason: 'motivo=${res.motivoNoCorrio}');

      // El PRIMER batch es el Paso 1: pregunta por la de
      // historia y por la candidata — NUNCA por la nueva.
      final primerBatch =
          servidor.eventos.firstWhere((e) => e.startsWith('batch:'));
      expect(primerBatch, contains(_uuidHistoria));
      expect(primerBatch, contains(_uuidAtascada));
      expect(primerBatch, isNot(contains(_uuidNueva)),
          reason: 'la op nueva no gasta el RTT del Paso 1');

      // La nueva y la de historia subieron por su POST; la
      // atascada NO se re-subió (se resolvió por verificación).
      final posts = servidor.eventos
          .where((e) => e.startsWith('post:'))
          .join('\n');
      expect(posts, contains(_uuidNueva));
      expect(posts, contains(_uuidHistoria));
      expect(posts, isNot(contains(_uuidAtascada)),
          reason: 'F-10: la atascada aplicada no se degrada '
              'ni se reenvía');

      // Las tres confirman en la corrida (había 'enviada'
      // previas: el barrido inmediato de siempre corre).
      expect(await _estadoDe(_uuidNueva), 'aplicada');
      expect(await _estadoDe(_uuidHistoria), 'aplicada');
      expect(await _estadoDe(_uuidAtascada), 'aplicada');
    });
  });
}
