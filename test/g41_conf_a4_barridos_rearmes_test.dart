/// G41 (AUD-CONFIRMACIONES A4): tercer barrido de
/// confirmación con rearmes acotados. Tras un push limpio
/// los barridos diferidos eran solo dos (25 s y 65 s): si
/// el puente aún no había aplicado al segundo — su p90 en
/// horario de gym es 60,4 s — la op quedaba en
/// «Confirmación pendiente» hasta el pull de 2 min.
///
/// Contrato probado contra un doble en proceso:
/// - Si tras la etapa 2 la op sigue en vuelo, nace la
///   etapa 3 (instante absoluto tercero); si tras la 3
///   sigue, nace la 4; y ahí la cadena se detiene (tope:
///   2 rearmes) — el número de consultas en lote al
///   servidor es exactamente 4.
/// - En cuanto un barrido confirma la op, la cadena
///   muere: no hay más consultas.
/// - Si la etapa 1 ya confirmó, la etapa 2 ni siquiera
///   sale a la red (no quedan 'enviada': no-op local).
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

const _dbA4 = 'test_g41_a4.db';
const _uuid = 'g41a4000-0000-4000-8000-000000000001';

/// Doble en proceso: la op solo se reporta 'aplicada' en
/// el batch cuando [aplicada] es true; cada consulta en
/// lote queda contada en [batchLlamadas].
class _ServidorFalso {
  HttpServer? _srv;
  bool aplicada = false;
  int batchLlamadas = 0;

  int get puerto => _srv!.port;

  Future<void> arrancar() async {
    _srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _srv!.listen(_atender);
  }

  Future<void> cerrar() async => _srv?.close(force: true);

  void reiniciar() {
    aplicada = false;
    batchLlamadas = 0;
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
        batchLlamadas++;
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
  final dbPath = p.join(dir, _dbA4);
  await LocalDb.resetParaTest();
  for (final sufijo in ['', '-wal', '-shm']) {
    try {
      await File('$dbPath$sufijo').delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<void> _sembrarEnviada() async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': _uuid,
    'tipo': 'confirmar_entrega',
    'payload': jsonEncode({'cliente_id': 7}),
    'estado': 'enviada',
    'creada_ts': isoHabana(ahoraHabana()),
    'enviada_ts': isoHabana(ahoraHabana()),
  });
}

Future<String?> _estadoDe() async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('ops_queue',
      columns: ['estado'], where: 'op_uuid = ?', whereArgs: [_uuid]);
  return rows.isEmpty ? null : rows.first['estado'] as String?;
}

Future<void> _esperarHasta(bool Function() cond,
    {Duration tope = const Duration(seconds: 5)}) async {
  final limite = DateTime.now().add(tope);
  while (!cond()) {
    if (DateTime.now().isAfter(limite)) {
      fail('condición no alcanzada en $tope');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final servidor = _ServidorFalso();
  final engine = SyncEngine.instance;

  group('A4 · cadena de barridos con rearmes acotados', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = _dbA4;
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
      await _sembrarEnviada();
    });

    tearDown(() {
      engine.cancelarBarridosDiferidosParaTest();
    });

    void armar() {
      engine.armarBarridosDiferidosConfirmacionParaTest(
        primero: const Duration(milliseconds: 60),
        segundo: const Duration(milliseconds: 150),
        tercero: const Duration(milliseconds: 300),
        cuarto: const Duration(milliseconds: 450),
      );
    }

    test('rearme hasta confirmar y la cadena muere', () async {
      armar();
      await _esperarHasta(() => servidor.batchLlamadas >= 2);
      expect(await _estadoDe(), 'enviada');
      servidor.aplicada = true;
      final limite = DateTime.now().add(const Duration(seconds: 5));
      while (await _estadoDe() != 'aplicada') {
        if (DateTime.now().isAfter(limite)) {
          fail('la etapa 3 no confirmó la op');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(servidor.batchLlamadas, 3,
          reason: 'la confirmó el primer rearme (etapa 3)');
      // La cadena murió: pasado el instante de la etapa 4
      // no hay más consultas.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(servidor.batchLlamadas, 3);
    });

    test('nunca aplica: exactamente 4 barridos y la cadena se detiene',
        () async {
      armar();
      await _esperarHasta(() => servidor.batchLlamadas >= 4);
      expect(await _estadoDe(), 'enviada');
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(servidor.batchLlamadas, 4,
          reason: 'tope de 2 rearmes: no hay etapa 5');
    });

    test('confirmada en la etapa 1: la 2 no sale a la red', () async {
      servidor.aplicada = true;
      armar();
      final limite = DateTime.now().add(const Duration(seconds: 5));
      while (await _estadoDe() != 'aplicada') {
        if (DateTime.now().isAfter(limite)) {
          fail('la etapa 1 no confirmó la op');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      // Se deja pasar el instante de la etapa 2 y de los
      // rearmes: sin 'enviada' vivas, todo es no-op local.
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(servidor.batchLlamadas, 1);
    });
  });
}
