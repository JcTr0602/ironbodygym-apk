/// H-03 de Argón sobre la 1.38 (adjudicado CONFIRMADO el
/// 2026-11-22) — pata 1: la red de seguridad del refresco
/// puntual de H-BANCO-01 se hace DURABLE.
///
/// Hasta la 1.38 el conjunto vivía solo en RAM y el drenado
/// lo vaciaba ANTES del bucle de RPC: cualquier fallo perdía
/// el cliente con su op ya terminal. Discriminantes:
///
/// - H03-D1: anotación que solo existe en meta (una vida
///   anterior del proceso) + drenado con la red caída
///   (HTTP 500) → el cliente SIGUE anotado; al volver la
///   red, el siguiente drenado lo refresca y lo retira.
///   Sobre el código sin corregir, el primer drenado ya lo
///   habría perdido (ni siquiera lo conocía: vivía en RAM).
/// - H03-D2: `refrescarMirrorCliente` en false (otra op no
///   terminal en vuelo para el cliente) → sigue anotado;
///   cuando la op terminaliza, el drenado lo consume.
/// - H03-D3: la anotación nace durable desde el propio
///   cierre sin-escritura (hueco de cobertura que la
///   adjudicación anotó en H-15: el drenado y el desenlace
///   'sin_dato' no se ejercitaban).
///
/// Servidor falso sintético (patrón de la casa, el de
/// hbanco138_bajada_test.dart).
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

/// Modo de la RPC obtener_estado_cliente: 'ok' responde el
/// estado sembrado; 'error' devuelve HTTP 500 (red caída /
/// pasarela rota a mitad del ciclo de drenado).
String rpcModo = 'ok';

/// Estado autoritativo por cliente que la RPC devuelve.
Map<int, Map<String, dynamic>> estadoPorCliente = {};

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
  final esDueno = email.startsWith('jctr0602');
  return {
    'access_token': esDueno
        ? _jwt('uuid-dueno', email,
            {'rol': 'admin', 'telegram_id': 735772141})
        : _jwt('73a223cb-1dc8-42a8-85a2-33e8ee18d1b0', email,
            {'telegram_id': 0}),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-falso',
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
        final email =
            (jsonDecode(cuerpo) as Map)['email'] as String? ?? '';
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(_respuestaAuth(email)));
      } else if (req.method == 'POST' &&
          path.endsWith('/rpc/obtener_estado_cliente')) {
        final cuerpo = await utf8.decoder.bind(req).join();
        final cid = (jsonDecode(cuerpo) as Map)['p_id'] as int;
        res.headers.contentType = ContentType.json;
        if (rpcModo == 'error') {
          res.statusCode = 500;
          res.write('{"message":"boom transporte"}');
        } else {
          final fila = estadoPorCliente[cid];
          res.write(fila == null
              ? 'null'
              : jsonEncode({'data': fila, 'sync_seq': 900}));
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
  set connectionTimeout(Duration? v) => _interno.connectionTimeout = v;
  @override
  Duration get idleTimeout => _interno.idleTimeout;
  @override
  set idleTimeout(Duration v) => _interno.idleTimeout = v;
  @override
  int? get maxConnectionsPerHost => _interno.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? v) => _interno.maxConnectionsPerHost = v;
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
}

int _seq = 9300;

Future<void> _espejoCliente(
    Database db, int cid, String pagadoHasta) async {
  await db.insert('clientes', {
    'id': cid,
    'data': jsonEncode({
      'id': cid,
      'nombre': 'Cliente H03 $cid',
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
  LocalDb.nombreArchivoDbForzado = 'test_hbanco01_h03_drenado.db';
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
    estadoPorCliente = {};
    await _bdVacia();
  });

  test('H03-D1: drenado con la red caída no pierde al '
      'cliente; el siguiente ciclo lo refresca', () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    final local = LocalDb.instance;
    final raw = await local.db;
    await _espejoCliente(raw, 601, '2026-12-20');
    // Anotación de una vida ANTERIOR del proceso: existe
    // solo en meta; la RAM del motor nunca la conoció.
    await local.anotarRefrescoSinEscrituraPendiente(601);
    expect(SyncEngine.instance.refrescoSinEscrituraPendientesParaTest,
        isNot(contains(601)));

    // El ciclo se corta a mitad (HTTP 500 en la RPC).
    rpcModo = 'error';
    await SyncEngine.instance.drenarRefrescosSinEscrituraParaTest();
    expect(await local.refrescosSinEscrituraPendientes(),
        contains(601),
        reason: 'con la red caída el cliente SIGUE anotado: '
            'antes del arreglo el drenado lo vaciaba antes de '
            'intentarlo y se perdía con la op ya terminal');
    expect((await _filaCliente(601))['pagado_hasta'], '2026-12-20',
        reason: 'el espejo no se tocó');

    // Vuelve la red: el siguiente ciclo lo consume.
    rpcModo = 'ok';
    estadoPorCliente[601] = {
      'id': 601,
      'nombre': 'Cliente H03 601',
      'pagado_hasta': '2026-11-20',
      'cuenta_casa': 1,
    };
    await SyncEngine.instance.drenarRefrescosSinEscrituraParaTest();
    expect((await _filaCliente(601))['pagado_hasta'], '2026-11-20',
        reason: 'el refresco reanudado pisa el espejo con el '
            'autoritativo del servidor');
    expect(await local.refrescosSinEscrituraPendientes(),
        isNot(contains(601)),
        reason: 'consumado el refresco, sale del conjunto');
    expect(SyncEngine.instance.refrescoSinEscrituraPendientesParaTest,
        isNot(contains(601)));
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('H03-D2: refrescarMirrorCliente en false (op no '
      'terminal en vuelo) deja al cliente anotado', () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    final local = LocalDb.instance;
    final raw = await local.db;
    await _espejoCliente(raw, 602, '2026-12-20');
    await local.anotarRefrescoSinEscrituraPendiente(602);
    // Otra op del mismo cliente sigue en vuelo: la guarda
    // de refrescarMirrorCliente se niega a pisar el espejo.
    await raw.insert('ops_queue', {
      'op_uuid': 'h03-d2-op',
      'tipo': 'pago_mensual',
      'payload': jsonEncode({'cliente_id': 602}),
      'estado': 'pendiente',
      'creada_ts': '2026-11-21T10:00:00-04:00',
    });
    rpcModo = 'ok';
    estadoPorCliente[602] = {
      'id': 602,
      'nombre': 'Cliente H03 602',
      'pagado_hasta': '2026-11-20',
    };

    await SyncEngine.instance.drenarRefrescosSinEscrituraParaTest();
    expect(await local.refrescosSinEscrituraPendientes(),
        contains(602),
        reason: 'refresco rechazado por la guarda ≠ refresco '
            'hecho: el cliente no sale del conjunto');
    expect((await _filaCliente(602))['pagado_hasta'], '2026-12-20');

    // La op en vuelo terminaliza: el próximo drenado consume.
    await raw.update('ops_queue', {'estado': 'aplicada'},
        where: 'op_uuid=?', whereArgs: ['h03-d2-op']);
    await SyncEngine.instance.drenarRefrescosSinEscrituraParaTest();
    expect((await _filaCliente(602))['pagado_hasta'], '2026-11-20');
    expect(await local.refrescosSinEscrituraPendientes(),
        isNot(contains(602)));
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('H03-D3: la anotación nace durable desde el cierre '
      'sin-escritura (desenlace sin_dato)', () async {
    final local = LocalDb.instance;
    final raw = await local.db;
    const cid = 603;
    const uuid = 'h03-d3';
    await _espejoCliente(raw, cid, '2026-11-20');
    await local.updateMirrorPagadoHasta(cid, '2026-12-20');
    await local.registrarProcedenciaPago(cid, uuid);
    await raw.insert('ops_queue', {
      'op_uuid': uuid,
      'tipo': 'pago_mensual',
      'payload': jsonEncode({
        'cliente_id': cid,
        'monto': 2000,
        'metodo': 'efectivo',
        'periodo': 'mensual',
        'meses': 1,
        'fecha': '2026-11-21',
        'pagado_hasta': '2026-12-20',
        'pagado_hasta_anterior': '2026-11-20',
      }),
      'estado': 'enviada',
      'creada_ts': '2026-11-21T10:00:00-04:00',
    });

    await SyncEngine.instance.barridoConfirmacion(
      verificar: (uuids) async => {
        for (final u in uuids)
          u: (
            estado: 'aplicada',
            resultado: {
              'ok': true,
              // casa_sin_cargo SIN la clave pagado_hasta: el
              // desenlace es 'sin_dato' y el único remedio es
              // la red — que ahora nace durable.
              'resultado': {'cliente_id': cid, 'casa_sin_cargo': true},
            },
            error: null,
          ),
      },
    );

    expect(await local.refrescosSinEscrituraPendientes(),
        contains(cid),
        reason: 'la anotación se lee de la meta: sobreviviría '
            'a la muerte del proceso en este mismo instante');
    expect(SyncEngine.instance.refrescoSinEscrituraPendientesParaTest,
        contains(cid));
  }, timeout: const Timeout(Duration(seconds: 120)));
}
