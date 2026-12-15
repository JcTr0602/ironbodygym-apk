/// Argón M4A-02 (adjudicado): guardas del drenado H-03 de
/// refrescos sin-escritura.
///
/// El drenado disparaba la RPC `obtener_estado_cliente`
/// sin guarda de sesión, con un catch genérico que tragaba
/// SessionExpired (seguía quemando un viaje por cliente
/// contra la sesión muerta), con cast duro de `sync_seq`
/// (un seq como texto dejaba al cliente anotado para
/// siempre, sin rastro) y sin vaciar las anotaciones al
/// vencer la sesión ni al resincronizar por huella (el
/// primer drenado del rol entrante disparaba contra
/// clientes anotados bajo el rol anterior).
///
/// Discriminantes:
/// - M4A02-D1: la RPC devuelve `sync_seq` como TEXTO → el
///   refresco se consuma igual y el cliente sale del
///   conjunto. Sin corregir: el cast revienta, el catch lo
///   traga y el cliente queda anotado con el espejo viejo.
/// - M4A02-D2: resync por huella → el conjunto durable se
///   vacía. Sin corregir: la anotación sobrevive al cambio
///   de rol.
/// - M4A02-D3: la RPC responde 401 con refresco inútil
///   (SessionExpired a mitad del drenado) → el vencimiento
///   se procesa y el conjunto durable queda VACÍO, con el
///   espejo intacto. Sin corregir: la excepción se traga y
///   ambos clientes siguen anotados.
///
/// Servidor falso sintético (patrón de la casa, el de
/// hbanco01_h03_drenado_test.dart). El test del 401 va el
/// ÚLTIMO: deja marcada la corrida del motor singleton.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

/// Modo de la RPC: 'ok' | 'error' (500) | '401'.
String rpcModo = 'ok';

/// Si true, la RPC devuelve `sync_seq` como texto ('900').
bool rpcSeqTexto = false;

/// Estado autoritativo por cliente que la RPC devuelve.
Map<int, Map<String, dynamic>> estadoPorCliente = {};

String _jwt(String sub, String email, Map<String, dynamic> appMeta,
    {int extraSegundos = 3600}) {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  final exp =
      (DateTime.now().millisecondsSinceEpoch ~/ 1000) + extraSegundos;
  final payload = jsonEncode({
    'exp': exp,
    'sub': sub,
    'email': email,
    'aud': 'authenticated',
    'role': 'authenticated',
    'app_metadata': appMeta,
    'user_metadata': <String, dynamic>{},
  });
  return '${b64('{"alg":"HS256","typ":"JWT"}')}.${b64(payload)}.firma';
}

Map<String, dynamic> _respuestaAuth(String email,
    {bool esRefresco = false}) {
  final esDueno = email.startsWith('jctr0602');
  // El refresco devuelve un token DISTINTO (exp mayor):
  // el pipeline lo adopta y el reintento vuelve a la RPC,
  // que sigue en 401 → SessionExpired.
  final extra = esRefresco ? 7200 : 3600;
  return {
    'access_token': esDueno
        ? _jwt('uuid-dueno', email,
            {'rol': 'admin', 'telegram_id': 735772141},
            extraSegundos: extra)
        : _jwt('73a223cb-1dc8-42a8-85a2-33e8ee18d1b0', email,
            {'telegram_id': 0},
            extraSegundos: extra),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-falso-$extra',
    'user': {
      'id': esDueno
          ? 'uuid-dueno'
          : '73a223cb-1dc8-42a8-85a2-33e8ee18d1b0',
      'email': email,
      'aud': 'authenticated',
      'app_metadata': esDueno
          ? {'rol': 'admin', 'telegram_id': 735772141}
          : {'telegram_id': 0},
      'user_metadata': <String, dynamic>{},
    },
  };
}

Future<HttpServer> _servidorFake() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final path = req.uri.path;
    final res = req.response;
    try {
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        final cuerpo = await utf8.decoder.bind(req).join();
        final esRefresco = cuerpo.contains('refresh_token');
        var email = 'pruebabanco@ironbody.gym';
        try {
          final e = (jsonDecode(cuerpo) as Map)['email'] as String?;
          if (e != null && e.isNotEmpty) email = e;
        } catch (_) {}
        res.headers.contentType = ContentType.json;
        res.write(
            jsonEncode(_respuestaAuth(email, esRefresco: esRefresco)));
      } else if (req.method == 'POST' &&
          path.endsWith('/rpc/obtener_estado_cliente')) {
        final cuerpo = await utf8.decoder.bind(req).join();
        final cid = (jsonDecode(cuerpo) as Map)['p_id'] as int;
        res.headers.contentType = ContentType.json;
        if (rpcModo == 'error') {
          res.statusCode = 500;
          res.write('{"message":"boom transporte"}');
        } else if (rpcModo == '401') {
          res.statusCode = 401;
          res.write('{"message":"JWT expired"}');
        } else {
          final fila = estadoPorCliente[cid];
          res.write(fila == null
              ? 'null'
              : jsonEncode({
                  'data': fila,
                  'sync_seq': rpcSeqTexto ? '900' : 900,
                }));
        }
      } else if (req.method == 'POST' &&
          path.endsWith('/rpc/obtener_estado_clientes')) {
        // 1.51 (SYNC-OPT-06): este servidor falso es un
        // servidor VIEJO — no expone la RPC batch y responde
        // como PostgREST de verdad (404 PGRST202), para que el
        // drenado degrade a la vía individual transitoria.
        res.statusCode = 404;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({
          'code': 'PGRST202',
          'message': 'Could not find the function public.'
              'obtener_estado_clientes(p_ids) in the schema cache',
        }));
      } else if (req.method == 'POST') {
        res.statusCode = 201;
        res.write('[]');
      } else if (req.method == 'GET') {
        res.headers.contentType = ContentType.json;
        res.write('[]');
      } else {
        res.statusCode = 204;
      }
    } finally {
      await res.close();
    }
  });
  return server;
}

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
          Future<bool> Function(String host, int port, String scheme,
                  String? realm)?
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
  void addProxyCredentials(
          String host, int port, String realm, HttpClientCredentials c) =>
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
  Future<HttpClientRequest> postUrl(Uri url) =>
      _interno.postUrl(_u(url));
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

Future<void> _entrarComo(String email) async {
  final clave = 'clave'.split('').reversed.join();
  await Supabase.instance.client.auth
      .signInWithPassword(email: email, password: clave);
}

Future<void> _bdVacia() async {
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  await db.delete('ops_queue');
  await db.delete('meta');
  await db.delete('clientes');
}

int _seq = 9400;

Future<void> _espejoCliente(
    Database db, int cid, String pagadoHasta) async {
  await db.insert('clientes', {
    'id': cid,
    'data': jsonEncode({
      'id': cid,
      'nombre': 'Cliente M4A02 $cid',
      'pagado_hasta': pagadoHasta,
    }),
    'sync_seq': _seq++,
  });
}

Future<Map<String, dynamic>> _filaCliente(int cid) async {
  final filas = await LocalDb.instance.mirrorPorIds('clientes', [cid]);
  return filas.single;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_m4a02.db';
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    server = await _servidorFake();
    HttpOverrides.global = _RedirigirSupabase(server.port);
    await Supabase.initialize(
        url: AppConfig.supabaseUrl, publishableKey: 'dummy');
  });

  tearDownAll(() async {
    await server.close(force: true);
    HttpOverrides.global = null;
    LocalDb.nombreArchivoDbForzado = null;
  });

  setUp(() async {
    rpcModo = 'ok';
    rpcSeqTexto = false;
    estadoPorCliente = {};
    await _bdVacia();
  });

  test('M4A02-D1: sync_seq como texto no atasca el refresco',
      () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    final local = LocalDb.instance;
    final raw = await local.db;
    await _espejoCliente(raw, 701, '2026-12-20');
    await local.anotarRefrescoSinEscrituraPendiente(701);
    rpcSeqTexto = true;
    estadoPorCliente[701] = {
      'id': 701,
      'nombre': 'Cliente M4A02 701',
      'pagado_hasta': '2026-11-20',
    };

    await SyncEngine.instance.drenarRefrescosSinEscrituraParaTest();

    expect((await _filaCliente(701))['pagado_hasta'], '2026-11-20',
        reason: 'el seq como texto se lee con enteroTolerante '
            'y el refresco pisa el espejo');
    expect(await local.refrescosSinEscrituraPendientes(),
        isNot(contains(701)),
        reason: 'consumado el refresco, el cliente sale del '
            'conjunto (antes el cast lo dejaba anotado para '
            'siempre, sin rastro)');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('M4A02-D2: el resync por huella vacía el conjunto '
      'durable', () async {
    await _entrarComo('jctr0602@ironbody.gym');
    final local = LocalDb.instance;
    await local.setMeta('espejo_owner_fingerprint', 'huella-vieja');
    await local.anotarRefrescoSinEscrituraPendiente(703);
    expect(await local.refrescosSinEscrituraPendientes(),
        contains(703));

    final r = await SyncEngine.instance
        .resyncEspejoSiCambioHuella('huella-nueva');

    expect(r.resyncHecho, isTrue);
    expect(await local.refrescosSinEscrituraPendientes(), isEmpty,
        reason: 'las anotaciones eran del rol anterior: el '
            'resync las vacía en vez de dejar que el primer '
            'drenado del rol nuevo dispare contra ellas');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('M4A02-D3: SessionExpired a mitad del drenado lo '
      'corta y vacía las anotaciones', () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    final local = LocalDb.instance;
    final raw = await local.db;
    await _espejoCliente(raw, 704, '2026-12-20');
    await _espejoCliente(raw, 705, '2026-12-20');
    await local.anotarRefrescoSinEscrituraPendiente(704);
    await local.anotarRefrescoSinEscrituraPendiente(705);
    rpcModo = '401';

    await SyncEngine.instance.drenarRefrescosSinEscrituraParaTest();

    // El vaciado corre en la cadena de vencimiento (sin
    // esperar): se sondea la meta unos segundos.
    var vacio = false;
    for (var i = 0; i < 30 && !vacio; i++) {
      vacio =
          (await local.refrescosSinEscrituraPendientes()).isEmpty;
      if (!vacio) {
        await Future<void>.delayed(
            const Duration(milliseconds: 100));
      }
    }
    expect(vacio, isTrue,
        reason: 'al vencer la sesión, las anotaciones se '
            'vacían (RAM y durable); sin corregir, la '
            'SessionExpired se tragaba y ambos clientes '
            'seguían anotados bajo la sesión muerta');
    expect((await _filaCliente(704))['pagado_hasta'], '2026-12-20',
        reason: 'el espejo no se tocó');
    expect((await _filaCliente(705))['pagado_hasta'], '2026-12-20');
  }, timeout: const Timeout(Duration(seconds: 120)));
}
