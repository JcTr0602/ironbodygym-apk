/// 1.41 · Cazador de la corrección del pase Neon
/// N141-04-01 (ALTO, adjudicado en ADJ_N141-04): la
/// cadena de barridos de confirmación y el temporizador
/// de empuje por retención rearman tras awaits sin
/// guarda de generación — si la sesión cae mientras un
/// barrido espera la red, la cancelación no lo alcanza
/// y la cadena RESUCITA, pudiendo consultar las
/// 'enviada' de la sesión anterior con el token del
/// siguiente usuario (el caso extremo de Y-07).
///
/// Contrato probado contra un doble en proceso:
/// - Barrido de la etapa 2 EN VUELO + cancelación: al
///   volver la red con saldo, NO nace la etapa 3.
/// - Una cadena armada DESPUÉS de la cancelación sí
///   funciona (la generación no envenena lo nuevo).
/// - programarEmpujeAlVencerRetencion cancelado durante
///   su await de BD: no arma el temporizador y el push
///   no sale; sin cancelación, arma y el push sale.
library;

import 'dart:async';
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

const _dbN = 'test_neon_n141_04.db';
const _uuidEnviada = 'n1410400-0000-4000-8000-000000000001';
const _uuidRetenida = 'n1410400-0000-4000-8000-000000000002';

/// Doble en proceso: el batch nunca aplica (la op queda
/// en vuelo y el saldo «quedan» es siempre positivo);
/// la llamada [compuertaEnLlamada] del batch se retiene
/// hasta que el test abre la compuerta — el barrido en
/// vuelo que la cancelación debe invalidar.
class _ServidorFalso {
  HttpServer? _srv;
  int batchLlamadas = 0;
  int syncOpsPosts = 0;
  Completer<void>? compuerta;
  int compuertaEnLlamada = -1;

  int get puerto => _srv!.port;

  Future<void> arrancar() async {
    _srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _srv!.listen(_atender);
  }

  Future<void> cerrar() async => _srv?.close(force: true);

  void reiniciar() {
    batchLlamadas = 0;
    syncOpsPosts = 0;
    compuerta = null;
    compuertaEnLlamada = -1;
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
    // Se drena el cuerpo (el doble no lo inspecciona).
    await utf8.decoder.bind(req).join();
    try {
      if (path == '/auth/v1/token') {
        return _responder(req, 200, _auth());
      }
      if (req.method == 'POST' &&
          path == '/rest/v1/rpc/op_aplicada_con_resultado_batch') {
        batchLlamadas++;
        if (batchLlamadas == compuertaEnLlamada &&
            compuerta != null) {
          await compuerta!.future;
        }
        // Nunca aplica: la op sigue en vuelo.
        return _responder(req, 200, '[]');
      }
      if (req.method == 'POST' && path == '/rest/v1/sync_ops') {
        syncOpsPosts++;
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
  final dbPath = p.join(dir, _dbN);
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
    'op_uuid': _uuidEnviada,
    'tipo': 'confirmar_entrega',
    'payload': jsonEncode({'cliente_id': 7}),
    'estado': 'enviada',
    'creada_ts': isoHabana(ahoraHabana()),
    'enviada_ts': isoHabana(ahoraHabana()),
  });
}

Future<void> _esperarHasta(bool Function() cond,
    {Duration tope = const Duration(seconds: 6)}) async {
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

  group('N141-04-01 · la cancelación invalida lo en vuelo', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = _dbN;
      await servidor.arrancar();
      HttpOverrides.global = _RedirigirSupabase(servidor.puerto);
      await Supabase.initialize(
          url: AppConfig.supabaseUrl, publishableKey: 'dummy');
      await Supabase.instance.client.auth.signInWithPassword(
        email: 'jctr0602@ironbody.gym',
        password: 'falso',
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
      engine.cancelarEmpujeRetencionParaTest();
      engine.onArrancarSegundoPlano = null;
      await _bdVacia();
    });

    tearDown(() {
      engine.cancelarBarridosDiferidosParaTest();
      engine.cancelarEmpujeRetencionParaTest();
      engine.onArrancarSegundoPlano = null;
    });

    test('barrido en vuelo + cancelación: la etapa 3 no '
        'nace al volver la red', () async {
      await _sembrarEnviada();
      servidor.compuerta = Completer<void>();
      servidor.compuertaEnLlamada = 2;
      engine.armarBarridosDiferidosConfirmacionParaTest(
        primero: const Duration(milliseconds: 60),
        segundo: const Duration(milliseconds: 150),
        tercero: const Duration(milliseconds: 500),
        cuarto: const Duration(milliseconds: 800),
      );
      // La etapa 2 está EN VUELO (su batch retenido).
      await _esperarHasta(() => servidor.batchLlamadas >= 2);
      // La sesión cae en ese hueco: la cancelación no
      // puede tocar el barrido en vuelo, solo puede
      // invalidarlo.
      engine.cancelarBarridosDiferidosParaTest();
      servidor.compuerta!.complete();
      // Sin la guarda, el rearme nacería a los ~350 ms
      // del retorno y la etapa 3 consultaría el batch.
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(servidor.batchLlamadas, 2,
          reason: 'la cadena cancelada no resucita: sin '
              'etapa 3 tras la cancelación');
      // Y una cadena NUEVA (la del siguiente usuario)
      // sí funciona: la generación no envenena lo nuevo.
      engine.armarBarridosDiferidosConfirmacionParaTest(
        primero: const Duration(milliseconds: 60),
        segundo: const Duration(milliseconds: 150),
        tercero: const Duration(milliseconds: 500),
        cuarto: const Duration(milliseconds: 800),
      );
      await _esperarHasta(() => servidor.batchLlamadas >= 4);
    });

    test('empuje por retención cancelado durante su '
        'await: el temporizador no nace', () async {
      await LocalDb.instance.queueOp(
        opUuid: _uuidRetenida,
        tipo: 'pago_mensual',
        payload: {'cliente_id': 1},
        retenerHastaIso: isoHabana(
            ahoraHabana().add(const Duration(seconds: 2))),
      );
      engine.onArrancarSegundoPlano = () async {};
      // La llamada corre síncrona hasta su await de BD:
      // la cancelación cae dentro de ese hueco, como la
      // pérdida de sesión durante la lectura de la cola.
      final f = engine.programarEmpujeAlVencerRetencion();
      engine.cancelarBarridosDiferidosParaTest();
      await f;
      // El vencimiento era a los 2 s (+1 s de demora):
      // pasado ese instante, ningún push salió.
      await Future<void>.delayed(const Duration(seconds: 4));
      expect(servidor.syncOpsPosts, 0,
          reason: 'el temporizador de la sesión muerta '
              'no empuja en la siguiente');
    });

    test('control: sin cancelación, el empuje por '
        'retención arma y el push sale', () async {
      await LocalDb.instance.queueOp(
        opUuid: _uuidRetenida,
        tipo: 'pago_mensual',
        payload: {'cliente_id': 1},
        retenerHastaIso: isoHabana(
            ahoraHabana().add(const Duration(seconds: 2))),
      );
      engine.onArrancarSegundoPlano = () async {};
      await engine.programarEmpujeAlVencerRetencion();
      await _esperarHasta(() => servidor.syncOpsPosts >= 1);
    });
  });
}
