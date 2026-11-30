/// 1.39 · Optimización de sync G1 Piso A (adjudicación N1
/// nº 2–6) — CAZADOR del sello de actividad:
///
/// La vista viva expone `actividad_seq` (rowid de la fila más
/// reciente de la tabla actividad de gym.db, publicado por el
/// puente en el mismo PATCH que el feed). La app lo lee en una
/// lectura SEPARADA y tolerante y solo re-baja el feed (95 KB
/// en origen) cuando el sello cambió; la serie se pide si
/// cambió el sello O si la guardada no termina en hoy
/// (Habana), porque la serie se mueve con el calendario.
///
/// Casos (pull REAL contra un doble del contrato vivo):
///  G1-01 primer ciclo: sin sello local, el feed se pide y
///        el sello se guarda DESPUÉS del feed.
///  G1-02 sello igual + feed guardado + serie de hoy: el
///        select principal NO trae actividad y la serie NO
///        se pide (el ahorro real del ciclo vacío).
///  G1-03 sello igual pero serie vieja: la serie SÍ se pide.
///  G1-04 servidor sin la columna (400 en la lectura del
///        sello): comportamiento de hoy, feed pedido.
///  G1-05 sello igual pero SIN feed guardado: no se salta.
///  G1-06 sello NULL (puente aún no lo publica): no se salta
///        y no se escribe sello local.
///  G1-07 no-admin: aplicar el estado limpia también el
///        sello (la limpieza por rol lo incluye).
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

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

/// Peticiones que vio el doble (método + path + query).
final List<String> registro = [];

/// Perillas del doble.
/// -1 = la columna no existe (400); null = existe pero el
/// puente aún no publica (NULL en la vista).
int? selloServidor = 7;
bool selloColumnaExiste = true;

const _feedServido = <dynamic>[
  {'ts': '2026-11-24 10:00:00', 'accion': 'cobro', 'detalle': 'x'}
];

List<dynamic> _serieServida() => [
      {'fecha': '2026-11-22', 'total': 3},
      {'fecha': hoyHabanaIso(), 'total': 5},
    ];

String _jwtConExp(int exp, String email) {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  return '${b64('{"alg":"HS256","typ":"JWT"}')}'
      '.${b64('{"exp":$exp,"sub":"uuid-$email",'
          '"email":"$email","aud":"authenticated"}')}'
      '.firma';
}

Map<String, dynamic> _respuestaAuth(String email) {
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  final esAdmin = email.startsWith('jctr0602');
  return {
    'access_token': _jwtConExp(exp, email),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-falso',
    'user': {
      'id': 'uuid-$email',
      'email': email,
      'aud': 'authenticated',
      'app_metadata': {
        'provider': 'email',
        if (esAdmin) 'rol': 'admin' else 'rol': 'entrenador',
      },
      'user_metadata': <String, dynamic>{},
    },
  };
}

Future<HttpServer> _servidorFake() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      final cuerpo = await utf8.decoder.bind(req).join();
      registro.add('${req.method} $path?${req.uri.query}');
      res.headers.contentType = ContentType.json;
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        final email =
            (jsonDecode(cuerpo) as Map)['email'] as String? ?? '';
        res.write(jsonEncode(_respuestaAuth(email)));
      } else if (req.method == 'GET' &&
          path.endsWith('/rest/v1/sync_estado')) {
        final select = req.uri.queryParameters['select'] ?? '';
        if (select == 'actividad_seq') {
          if (!selloColumnaExiste) {
            res.statusCode = 400;
            res.write(jsonEncode({
              'code': 'PGRST204',
              'message': "Could not find the 'actividad_seq' column",
            }));
          } else {
            res.write(jsonEncode([
              {'actividad_seq': selloServidor}
            ]));
          }
        } else if (select.contains('actividad_serie')) {
          res.write(jsonEncode([
            {'actividad_serie': _serieServida()}
          ]));
        } else if (select.contains('conteos')) {
          res.write(jsonEncode([
            {'conteos': <String, dynamic>{}}
          ]));
        } else {
          res.write(jsonEncode([
            {
              'id': 1,
              'server_seq': 500,
              'ajustes': <String, dynamic>{},
              'usuarios': <dynamic>[],
              if (select.contains(',actividad')) 'actividad': _feedServido,
            }
          ]));
        }
      } else if (req.method == 'GET') {
        res.write('[]');
      } else if (req.method == 'POST') {
        res.statusCode = 201;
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

/// Reescribe SOLO el host de Supabase al servidor falso local
/// (mismo arnés que opt_sync_conteos_test).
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
  Future<HttpClientRequest> postUrl(Uri url) =>
      _interno.postUrl(_u(url));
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
  Future<HttpClientRequest> deleteUrl(Uri url) =>
      _interno.deleteUrl(_u(url));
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
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _interno.patchUrl(_u(url));
}

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_opt_sync_g1.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

List<String> get _lecturasPrincipales => registro
    .where((r) =>
        r.contains('/rest/v1/sync_estado') &&
        r.contains('server_seq,ajustes'))
    .toList();

bool get _seriePedida => registro.any((r) =>
    r.contains('/rest/v1/sync_estado') &&
    r.contains('select=actividad_serie'));

Future<void> _sembrarCicloPrevio({required bool conFeed}) async {
  final db = LocalDb.instance;
  await db.setMeta('sync_estado_actividad_seq', '7');
  // INT-GESTION (2026-11-27): ACT-IMPL-12 añadió la red de
  // las 24 h al salto del feed (selloActividadPermiteSalto):
  // sin marca de avance fresca, la igualdad de sellos ya no
  // basta y se fuerza una bajada que rearma la ventana. El
  // ciclo previo que este cazador siembra SÍ avanzó (bajó el
  // feed y guardó el sello), así que su marca va con él; sin
  // sembrarla, G1-02/G1-03 medían la red de seguridad y no
  // el salto.
  // G-INT-16: la marca nace ya con isoHabana() (con
  // desplazamiento), como la escribe el motor; la
  // interpretación de la legada ingenua la cubre el test
  // dirigido corr_gint_a13.
  await db.setMeta(
      'sync_estado_actividad_seq_ts', isoHabana(ahoraHabana()));
  if (conFeed) {
    await db.setMeta(
        'sync_estado_actividad', jsonEncode(_feedServido));
    await db.setMeta(
        'sync_estado_actividad_serie', jsonEncode(_serieServida()));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = 'test_opt_sync_g1.db';
    server = await _servidorFake();
    HttpOverrides.global = _RedirigirSupabase(server.port);
    await Supabase.initialize(
        url: AppConfig.supabaseUrl, publishableKey: 'dummy');
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'jctr0602@ironbody.gym',
      password: 'falso',
    );
  });

  tearDownAll(() async {
    HttpOverrides.global = null;
    await server.close(force: true);
  });

  setUp(() async {
    selloServidor = 7;
    selloColumnaExiste = true;
    await _bdVacia();
    registro.clear();
  });

  test('G1-01 · primer ciclo: feed pedido y sello guardado tras él',
      () async {
    expect(AuthService().isAdmin, isTrue);
    await SyncEngine.instance.pull();
    expect(_lecturasPrincipales, isNotEmpty);
    expect(_lecturasPrincipales.first.contains(',actividad'), isTrue,
        reason: 'sin sello local el feed se pide como hoy');
    expect(await LocalDb.instance.getMeta('sync_estado_actividad'),
        jsonEncode(_feedServido));
    expect(
        await LocalDb.instance.getMeta('sync_estado_actividad_seq'),
        '7',
        reason: 'el sello avanza DESPUÉS de guardar el feed');
    expect(_seriePedida, isTrue);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test(
      'G1-02 · sello igual + feed + serie de hoy: ni feed ni '
      'serie se piden', () async {
    await _sembrarCicloPrevio(conFeed: true);
    registro.clear();
    await SyncEngine.instance.pull();
    expect(_lecturasPrincipales, isNotEmpty);
    expect(_lecturasPrincipales.first.contains(',actividad'), isFalse,
        reason: 'con el sello igual, el select principal va '
            'SIN actividad (el ahorro del ciclo vacío)');
    expect(_seriePedida, isFalse,
        reason: 'la serie guardada ya termina en hoy: no se '
            'vuelve a pedir');
    expect(
        await LocalDb.instance.getMeta('sync_estado_actividad_seq'),
        '7');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('G1-03 · sello igual pero serie vieja: la serie SÍ se pide',
      () async {
    await _sembrarCicloPrevio(conFeed: true);
    await LocalDb.instance.setMeta(
        'sync_estado_actividad_serie',
        jsonEncode([
          {'fecha': '2026-11-20', 'total': 1}
        ]));
    registro.clear();
    await SyncEngine.instance.pull();
    expect(_lecturasPrincipales.first.contains(',actividad'), isFalse,
        reason: 'el feed sigue saltado: el sello no cambió');
    expect(_seriePedida, isTrue,
        reason: 'la serie se mueve con el calendario: la '
            'guardada no termina en hoy y hay que refrescarla');
    final serie = await LocalDb.instance
        .getMeta('sync_estado_actividad_serie');
    expect((jsonDecode(serie!) as List).last['fecha'],
        hoyHabanaIso());
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('G1-04 · servidor sin la columna (400): comportamiento de hoy',
      () async {
    selloColumnaExiste = false;
    await SyncEngine.instance.pull();
    expect(_lecturasPrincipales.first.contains(',actividad'), isTrue,
        reason: 'sin sello legible, el feed se pide en el '
            'select principal como siempre');
    expect(await LocalDb.instance.getMeta('sync_estado_actividad'),
        jsonEncode(_feedServido));
    expect(
        await LocalDb.instance.getMeta('sync_estado_actividad_seq'),
        isNull);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('G1-05 · sello igual pero SIN feed guardado: no se salta',
      () async {
    await _sembrarCicloPrevio(conFeed: false);
    registro.clear();
    await SyncEngine.instance.pull();
    expect(_lecturasPrincipales.first.contains(',actividad'), isTrue,
        reason: 'la compuerta exige la meta de actividad '
            'presente y no vacía (nº 6)');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('G1-06 · sello NULL (puente sin publicar): no se salta',
      () async {
    selloServidor = null;
    await SyncEngine.instance.pull();
    expect(_lecturasPrincipales.first.contains(',actividad'), isTrue);
    expect(
        await LocalDb.instance.getMeta('sync_estado_actividad_seq'),
        isNull,
        reason: 'un sello NULL no se guarda como si fuera un '
            'sello: el ciclo siguiente vuelve a intentarlo');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('G1-07 · no-admin: aplicar el estado limpia también el sello',
      () async {
    await _sembrarCicloPrevio(conFeed: true);
    await Supabase.instance.client.auth.signOut();
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'duany@ironbody.gym',
      password: 'falso',
    );
    expect(AuthService().isAdmin, isFalse);
    await SyncEngine.instance.aplicarEstadoServidor({
      'ajustes': <String, dynamic>{},
      'usuarios': <dynamic>[],
    });
    expect(await LocalDb.instance.getMeta('sync_estado_actividad'),
        isNull);
    expect(
        await LocalDb.instance.getMeta('sync_estado_actividad_serie'),
        isNull);
    expect(
        await LocalDb.instance.getMeta('sync_estado_actividad_seq'),
        isNull,
        reason: 'la limpieza por rol incluye el sello (nº 6): '
            'un admin posterior no hereda una compuerta '
            'cerrada sobre un feed borrado');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
