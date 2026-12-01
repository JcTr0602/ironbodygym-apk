/// G41 (AUD-CONFIRMACIONES A5): la confirmación ligera
/// post-push confirma también las ops. Hasta hoy,
/// `_doPullConfirmacion` hacía su viaje al servidor (leía
/// sync_estado y el mapa) sin preguntar por las ops en
/// 'enviada': una op aplicada por el puente justo tras el
/// push esperaba a los barridos diferidos o al pull.
///
/// Aislamiento de la pieza contra el doble en proceso:
/// el doble solo reporta la op 'aplicada' DESPUÉS de
/// servir el GET de sync_estado — es decir, el barrido
/// en-corrida de la subida la ve «en vuelo» y el único
/// batch que puede confirmarla es el de la confirmación
/// ligera (A5). Sin A5, la op quedaría 'enviada' al
/// volver push().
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

const _dbA5 = 'test_g41_a5.db';
const _uuid = 'g41a5000-0000-4000-8000-000000000001';

class _ServidorFalso {
  HttpServer? _srv;
  final List<String> eventos = [];
  bool aplicada = false;

  int get puerto => _srv!.port;

  Future<void> arrancar() async {
    _srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _srv!.listen(_atender);
  }

  Future<void> cerrar() async => _srv?.close(force: true);

  void reiniciar() {
    eventos.clear();
    aplicada = false;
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
        eventos.add('batch');
        final args = jsonDecode(cuerpo) as Map;
        final uuids = (args['p_uuids'] as List).map((e) => '$e').toList();
        return _responder(req, 200, [
          for (final u in uuids)
            if (aplicada)
              {
                'op_uuid': u,
                'estado': 'aplicada',
                'resultado': {'ok': true},
                'error': null,
              }
        ]);
      }
      if (req.method == 'GET' && path == '/rest/v1/sync_estado') {
        eventos.add('sync_estado');
        // El puente «aplica» en este instante: todo batch
        // posterior la ve aplicada; los anteriores, en vuelo.
        aplicada = true;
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
        eventos.add('get:$path');
        return _responder(req, 200, '[]');
      }
      if (req.method == 'POST' && path == '/rest/v1/sync_ops') {
        eventos.add('post_ops');
        return _responder(req, 201, '[]');
      }
      return _responder(req, 201, '[]');
    } catch (e) {
      return _responder(req, 500, {'error': '$e'});
    }
  }
}

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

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
  Future<HttpClientRequest> open(String method, String host, int port,
          String path) =>
      _interno.open(method, _h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _interno.openUrl(method, _u(url));
  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      open('get', host, port, path);
  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('get', url);
  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      open('post', host, port, path);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('post', url);
  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      open('put', host, port, path);
  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('put', url);
  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      open('delete', host, port, path);
  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => openUrl('delete', url);
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      open('patch', host, port, path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) => openUrl('patch', url);
  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      open('head', host, port, path);
  @override
  Future<HttpClientRequest> headUrl(Uri url) => openUrl('head', url);
  @override
  void close({bool force = false}) => _interno.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, _dbA5);
  await LocalDb.resetParaTest();
  for (final sufijo in ['', '-wal', '-shm']) {
    try {
      await File('$dbPath$sufijo').delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<String?> _estadoDe() async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('ops_queue',
      columns: ['estado'], where: 'op_uuid = ?', whereArgs: [_uuid]);
  return rows.isEmpty ? null : rows.first['estado'] as String?;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final servidor = _ServidorFalso();
  final engine = SyncEngine.instance;

  group('A5 · la confirmación ligera confirma las ops', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = _dbA5;
      await servidor.arrancar();
      HttpOverrides.global = _RedirigirSupabase(servidor.puerto);
      await Supabase.initialize(
          url: AppConfig.supabaseUrl, publishableKey: 'dummy');
      await Supabase.instance.client.auth.signInWithPassword(
        email: 'jctr0602@ironbody.gym',
        password: 'clave-falsa',
      );
      expect(AuthService().loggedIn, isTrue);
    });

    tearDownAll(() async {
      await servidor.cerrar();
      HttpOverrides.global = null;
    });

    setUp(() async {
      servidor.reiniciar();
      engine.cancelarBarridosDiferidosParaTest();
      await _bdVacia();
      final db = await LocalDb.instance.db;
      await db.insert('ops_queue', {
        'op_uuid': _uuid,
        'tipo': 'confirmar_entrega',
        'payload': jsonEncode({'cliente_id': 7}),
        'estado': 'enviada',
        'creada_ts': isoHabana(ahoraHabana()),
        'enviada_ts': isoHabana(ahoraHabana()),
      });
      await LocalDb.instance.setMeta('server_seq', '400');
    });

    tearDown(() {
      engine.cancelarBarridosDiferidosParaTest();
    });

    test('push sin subidas: la op enviada queda confirmada por la '
        'confirmación ligera, sin pull completo', () async {
      final res = await engine.push();
      expect(res.corrio, isTrue, reason: 'motivo=${res.motivoNoCorrio}');

      // La op quedó confirmada al volver el push.
      expect(await _estadoDe(), 'aplicada');

      // Y la confirmó el batch POSTERIOR al sync_estado
      // (el de A5): el anterior la vio en vuelo.
      final idxEstado = servidor.eventos.indexOf('sync_estado');
      expect(idxEstado, greaterThanOrEqualTo(0),
          reason: 'eventos: ${servidor.eventos}');
      final trasEstado = servidor.eventos.sublist(idxEstado + 1);
      expect(trasEstado.where((e) => e == 'batch').length,
          greaterThanOrEqualTo(1),
          reason: 'eventos: ${servidor.eventos}');

      // Sin pull completo: ninguna tabla de datos se bajó…
      expect(
          servidor.eventos
              .where((e) =>
                  e.startsWith('get:/rest/v1/clientes') ||
                  e.startsWith('get:/rest/v1/pagos'))
              .length,
          0,
          reason: 'eventos: ${servidor.eventos}');
      // …y la meta server_seq no avanzó (guarda G3 nº 21):
      // la ligera confirma en memoria, no escribe el cursor.
      expect(await LocalDb.instance.getMeta('server_seq'), '400');
    });
  });
}
