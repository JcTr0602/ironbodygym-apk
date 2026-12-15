/// SYNC-OPT-06 · parte APP (1.51): el drenado de refrescos
/// sin-escritura consume la RPC batch `obtener_estado_clientes`
/// en lotes de 50.
///
/// Hasta la 1.50 eran N POST individuales a
/// `obtener_estado_cliente` (20 s c/u): con red caída, 3
/// timeouts quemaban el presupuesto de 60 s y el resto esperaba
/// ciclos. Discriminantes del pliego:
///
/// - B1: 6 clientes y la batch CUELGA (timeout) → 1 sola
///   petición batch, 0 individuales, los 6 siguen anotados y el
///   drenado se detiene (sin cascada).
/// - B2: mixto con batch sana: inexistente (null explícito →
///   sigue anotado), bloqueado (op local no terminal → sigue
///   anotado) y sanos (aplicados y retirados), con 1 petición.
/// - B3: 120 clientes y el 2º lote cae (500) → el 1º queda
///   consumado, no arranca un 3º lote y el resto sigue anotado;
///   el fallo de lote NO cae a la vía individual.
/// - B4: servidor SIN la RPC (404 PGRST202: app nueva contra
///   servidor viejo) → vía individual transitoria dentro del
///   presupuesto; sesión muerta tras el 2º cliente → el resto
///   ni se aplica ni sale del conjunto.
///
/// Servidor falso sintético (patrón de la casa).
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

/// ¿El servidor falso expone la RPC batch?
bool servidorConBatch = true;

/// Modo de la batch: 'ok' | 'cuelga' | 'fallaSegundoLote'.
String modoBatch = 'ok';

int postBatch = 0;
int postSingular = 0;

/// Clientes cuyo POST singular devuelve 401 (sesión muerta).
final Set<int> singular401 = {};

/// Cids de cada POST singular, en orden (para fijar a quién se
/// intentó, más allá del conteo bruto).
final List<int> singularCids = [];

/// Estado autoritativo por cliente (ambas RPC lo sirven).
Map<int, Map<String, dynamic>> estadoPorCliente = {};


Future<HttpServer> _servidorFake({int puerto = 0}) async {
  final server =
      await HttpServer.bind(InternetAddress.loopbackIPv4, puerto);
  server.listen((req) async {
    final path = req.uri.path;
    final res = req.response;
    try {
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        final cuerpo = await utf8.decoder.bind(req).join();
        final email =
            (jsonDecode(cuerpo) as Map)['email'] as String? ?? '';
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(_respuestaAuth(email)));
      } else if (req.method == 'POST' &&
          path.endsWith('/rpc/obtener_estado_clientes')) {
        postBatch++;
        final cuerpo = await utf8.decoder.bind(req).join();
        final ids = ((jsonDecode(cuerpo) as Map)['p_ids'] as List)
            .cast<int>();
        res.headers.contentType = ContentType.json;
        if (!servidorConBatch) {
          res.statusCode = 404;
          res.write(jsonEncode({
            'code': 'PGRST202',
            'message': 'Could not find the function public.'
                'obtener_estado_clientes(p_ids) in the schema cache',
          }));
        } else if (modoBatch == 'cuelga') {
          // Timeout colgado: responde mucho después del corte
          // del cliente (20 s); el tearDown cierra a la fuerza.
          await Future<void>.delayed(const Duration(seconds: 60));
          res.write('{}');
        } else if (modoBatch == 'fallaSegundoLote' && postBatch >= 2) {
          res.statusCode = 500;
          res.write('{"message":"boom lote"}');
        } else {
          final out = <String, dynamic>{};
          for (final cid in ids) {
            final fila = estadoPorCliente[cid];
            out['$cid'] = fila == null
                ? null
                : {'data': fila, 'sync_seq': 900};
          }
          res.write(jsonEncode(out));
        }
      } else if (req.method == 'POST' &&
          path.endsWith('/rpc/obtener_estado_cliente')) {
        postSingular++;
        final cuerpo = await utf8.decoder.bind(req).join();
        final cid = (jsonDecode(cuerpo) as Map)['p_id'] as int;
        singularCids.add(cid);
        res.headers.contentType = ContentType.json;
        if (singular401.contains(cid)) {
          res.statusCode = 401;
          res.write('{"message":"JWT expired"}');
        } else {
          final fila = estadoPorCliente[cid];
          res.write(fila == null
              ? 'null'
              : jsonEncode({'data': fila, 'sync_seq': 900}));
        }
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
      try {
        await res.close();
      } catch (_) {}
    }
  });
  return server;
}

String _jwt(String sub, String email, Map<String, dynamic> appMeta) {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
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

Map<String, dynamic> _respuestaAuth(String email) {
  return {
    'access_token': _jwt('73a223cb-1dc8-42a8-85a2-33e8ee18d1b0', email,
        {'telegram_id': 0}),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-falso',
    'user': {
      'id': '73a223cb-1dc8-42a8-85a2-33e8ee18d1b0',
      'email': email,
      'aud': 'authenticated',
      'app_metadata': {'telegram_id': 0},
      'user_metadata': <String, dynamic>{},
    },
  };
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
  Future<HttpClientRequest> headUrl(Uri url) => _interno.headUrl(_u(url));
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
  SyncEngine.instance.olvidarServidorSinTablasSeqParaTest();
  SyncEngine.instance.limpiarRefrescosSinEscrituraParaTest();
}



int _seq = 9300;

Future<void> _espejoCliente(Database db, int cid) async {
  await db.insert('clientes', {
    'id': cid,
    'data': jsonEncode({
      'id': cid,
      'nombre': 'Cliente B $cid',
      'pagado_hasta': '2026-12-20',
    }),
    'sync_seq': _seq++,
  });
}

Future<void> _sembrar(List<int> cids) async {
  final local = LocalDb.instance;
  final raw = await local.db;
  for (final cid in cids) {
    await _espejoCliente(raw, cid);
    await local.anotarRefrescoSinEscrituraPendiente(cid);
    estadoPorCliente[cid] = {
      'id': cid,
      'nombre': 'Cliente B $cid',
      'pagado_hasta': '2026-11-20',
    };
  }
}

Future<String?> _pagadoHasta(int cid) async {
  final filas = await LocalDb.instance.mirrorPorIds('clientes', [cid]);
  return filas.single['pagado_hasta'] as String?;
}


void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_sync_opt06.db';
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
    servidorConBatch = true;
    modoBatch = 'ok';
    postBatch = 0;
    postSingular = 0;
    singular401.clear();
    singularCids.clear();
    estadoPorCliente = {};
    await _bdVacia();
  });

  test('B1: batch colgada → 1 petición, los 6 anotados, '
      'sin cascada individual', () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    await _sembrar([601, 602, 603, 604, 605, 606]);
    modoBatch = 'cuelga';
    await SyncEngine.instance.drenarRefrescosSinEscrituraParaTest();
    expect(postBatch, 1,
        reason: 'un solo intento batch para los 6 (antes: 6 '
            'POST de 20 s en serie)');
    expect(postSingular, 0,
        reason: 'el fallo de lote NO cae a la vía individual');
    expect(await LocalDb.instance.refrescosSinEscrituraPendientes(),
        containsAll([601, 602, 603, 604, 605, 606]),
        reason: 'todos quedan anotados para el próximo ciclo');
  }, timeout: const Timeout(Duration(seconds: 240)));

  test('B2: mixto — inexistente y bloqueado siguen anotados; '
      'los sanos se aplican y salen, con 1 petición', () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    await _sembrar([611, 612, 613, 614]);
    // 611 no existe en el servidor: la batch lo trae null.
    estadoPorCliente.remove(611);
    // 612 tiene una op local no terminal: la guarda del espejo
    // se niega a pisarlo.
    final raw = await LocalDb.instance.db;
    await raw.insert('ops_queue', {
      'op_uuid': 'b2-op-612',
      'tipo': 'pago_mensual',
      'payload': jsonEncode({'cliente_id': 612}),
      'estado': 'pendiente',
      'creada_ts': '2026-11-21T10:00:00-04:00',
    });
    await SyncEngine.instance.drenarRefrescosSinEscrituraParaTest();
    expect(postBatch, 1);
    expect(postSingular, 0);
    final pendientes =
        await LocalDb.instance.refrescosSinEscrituraPendientes();
    expect(pendientes, containsAll([611, 612]),
        reason: 'null explícito no retira (regla de la red) y '
            'el bloqueado por op local tampoco sale');
    expect(pendientes, isNot(contains(613)));
    expect(pendientes, isNot(contains(614)));
    expect(await _pagadoHasta(613), '2026-11-20');
    expect(await _pagadoHasta(612), '2026-12-20',
        reason: 'el bloqueado no se pisa');
  }, timeout: const Timeout(Duration(seconds: 240)));

  test('B3: 120 clientes, el 2º lote cae → el 1º consumado, '
      'sin 3º lote y sin vía individual', () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    final cids = List.generate(120, (i) => 700 + i);
    await _sembrar(cids);
    modoBatch = 'fallaSegundoLote';
    await SyncEngine.instance.drenarRefrescosSinEscrituraParaTest();
    expect(postBatch, 2,
        reason: 'lote 1 ok, lote 2 caído y el drenado se '
            'detiene: no arranca un tercer lote');
    expect(postSingular, 0,
        reason: 'el fallo de lote no reproduce la serie '
            'individual');
    final pendientes =
        await LocalDb.instance.refrescosSinEscrituraPendientes();
    expect(pendientes.intersection(cids.take(50).toSet()), isEmpty,
        reason: 'el primer lote quedó consumado');
    expect(pendientes, containsAll(cids.skip(50)),
        reason: 'del lote caído en adelante, todos anotados');
  }, timeout: const Timeout(Duration(seconds: 240)));

  test('B4: sin la RPC en el servidor → vía individual '
      'transitoria; sesión muerta tras el 2º cliente corta sin '
      'aplicar ni retirar el resto', () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    await _sembrar([621, 622, 623, 624, 625, 626]);
    servidorConBatch = false;
    singular401.add(623);
    await SyncEngine.instance.drenarRefrescosSinEscrituraParaTest();
    expect(postBatch, 1,
        reason: 'la batch se intentó una vez y el 404 PGRST202 '
            'abrió la vía transitoria');
    expect(singularCids.toSet(), {621, 622, 623},
        reason: 'individual solo hasta la sesión muerta: 621 y '
            '622 consumados y el 401 de 623 (que _reqAuth puede '
            'reintentar una vez con token refrescado antes de '
            'declararla); 624+ jamás se intentaron');
    final pendientes =
        await LocalDb.instance.refrescosSinEscrituraPendientes();
    expect(pendientes, isNot(contains(621)));
    expect(pendientes, isNot(contains(622)));
    expect(pendientes, containsAll([623, 624, 625, 626]),
        reason: 'lo no procesado tras la sesión muerta ni se '
            'aplica ni sale del conjunto');
    expect(await _pagadoHasta(624), '2026-12-20',
        reason: 'el espejo de los no procesados no se tocó');
  }, timeout: const Timeout(Duration(seconds: 240)));
}
