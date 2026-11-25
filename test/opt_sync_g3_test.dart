/// 1.39 · Optimización de sync G3 (adjudicación N1 nº 21–24)
/// — CAZADOR de la confirmación ligera de push():
///
/// push() sin pullCompleto ya no hace el pull completo tras
/// subir: lee el estado con el select ligero
/// `server_seq,ajustes,usuarios`, fija el seq confirmado en
/// memoria (G#39) y aplica ajustes/directorio, pero NO
/// escribe la meta `server_seq` al alza (solo pull()/run()
/// la avanzan, con los watermarks). La limpieza del error
/// es por pierna (subida/sesión): un error de BAJADA vigente
/// NO se borra con una confirmación ligera. Borrados e
/// incidencias solo bajan si la compuerta de G2 los marca;
/// si se movieron las lápidas, la confirmación escala al
/// pull completo. Con pullCompleto: true, todo como hoy.
///
/// Casos contra un doble del contrato vivo:
///  G3-01 ligero limpio: select ligero, cero tablas espejo,
///        meta server_seq intacta, error de bajada intacto.
///  G3-02 ligero limpio con error de SUBIDA: sí se limpia.
///  G3-03 pullCompleto: pull entero (tablas pedidas, meta
///        server_seq avanza, limpieza total del error).
///  G3-04 incidencias marcadas por el mapa: sus 4 bajadas
///        corren; las tablas espejo no.
///  G3-05 borrados marcados: escala al pull completo.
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

/// Perilla del doble: el mapa tablas_seq servido.
Map<String, dynamic> mapaServido = const {};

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
        if (select == 'tablas_seq') {
          res.write(jsonEncode([
            {'tablas_seq': mapaServido}
          ]));
        } else if (select == 'actividad_seq') {
          res.write(jsonEncode([
            {'actividad_seq': 7}
          ]));
        } else if (select.contains('actividad_serie')) {
          res.write(jsonEncode([
            {'actividad_serie': <dynamic>[]}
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
              if (select.contains(',actividad'))
                'actividad': <dynamic>[],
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
/// (mismo arnés que opt_sync_g2_test).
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
      await File(p.join(dir, 'test_opt_sync_g3.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
  await LocalDb.instance.setMeta('ultimo_manifiesto', hoyHabanaIso());
  const purgables = [
    'clientes', 'pagos', 'pagos_diarios', 'suplementos',
    'ventas_suplementos', 'categorias_suplemento',
    'gympedia_articulos', 'turnos_apertura', 'adelantos',
    'nomina_liquidada', 'reservas', 'servicio_botes',
    'servicio_lotes', 'servicio_ventas', 'servicio_salidas',
    'servicio_agua_movimientos', 'servicio_compras',
    'servicio_pomos', 'gympedia_solicitudes',
    'permisos_bandeja', 'espejo_gympedia_borradores',
    'cliente_mediciones', 'cliente_congelaciones',
  ];
  for (final t in purgables) {
    await LocalDb.instance.setMeta('purga_v144_$t', '');
  }
  // El teléfono ya había confirmado hasta 400 en ciclos
  // anteriores: la meta server_seq arranca ahí.
  await LocalDb.instance.setMeta('server_seq', '400');
}

bool _pidio(String tablaSup) =>
    registro.any((r) => r.contains('/rest/v1/$tablaSup?'));

bool get _leyoEstadoLigero => registro.any((r) =>
    r.contains('/rest/v1/sync_estado') &&
    r.contains('select=server_seq,ajustes,usuarios') &&
    !r.contains('actividad'));

Future<void> _sembrarError(String codigo, String pierna) async {
  await LocalDb.instance.setMeta('last_sync_error', codigo);
  await LocalDb.instance.setMeta('last_sync_error_pierna', pierna);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = 'test_opt_sync_g3.db';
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
    mapaServido = const {
      'sync_borrados': 0,
      'sync_incidencias': 0,
      'sync_incidencias_tipos': 0,
      'sync_incidencias_comentarios': 0,
      'sync_incidencias_fotos': 0,
    };
    await _bdVacia();
    registro.clear();
  });

  test(
      'G3-01 · ligero: select ligero, sin tablas, meta '
      'server_seq intacta y error de bajada intacto', () async {
    expect(AuthService().isAdmin, isTrue);
    await _sembrarError('bajada_incompleta', 'bajada');
    final res = await SyncEngine.instance.push();
    expect(res.corrio, isTrue);
    expect(_leyoEstadoLigero, isTrue,
        reason: 'la confirmación lee el estado con el select '
            'ligero, sin actividad');
    expect(_pidio('sync_clientes'), isFalse,
        reason: 'la confirmación ligera no baja tablas');
    expect(_pidio('sync_pagos'), isFalse);
    expect(await LocalDb.instance.getMeta('server_seq'), '400',
        reason: 'la meta server_seq NO la escribe la '
            'confirmación (nº 21): solo pull()/run() la '
            'avanzan, con los watermarks');
    expect(await LocalDb.instance.getMeta('last_sync_error'),
        'bajada_incompleta',
        reason: 'la limpieza por pierna no toca un error de '
            'bajada que la confirmación no verificó (F-6)');
    expect(
        await LocalDb.instance.getMeta('last_sync_error_pierna'),
        'bajada');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('G3-02 · ligero: el error de SUBIDA sí se limpia',
      () async {
    await _sembrarError('subida_incompleta', 'subida');
    await SyncEngine.instance.push();
    expect(await LocalDb.instance.getMeta('last_sync_error'),
        anyOf(isNull, isEmpty),
        reason: 'la pierna subida está dentro del conjunto '
            'que la confirmación ligera sí limpia');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test(
      'G3-03 · pullCompleto: pull entero, meta avanza y '
      'limpieza total', () async {
    await _sembrarError('bajada_incompleta', 'bajada');
    await SyncEngine.instance.push(pullCompleto: true);
    expect(_pidio('sync_clientes'), isTrue,
        reason: 'con pullCompleto baja las tablas como hoy');
    expect(await LocalDb.instance.getMeta('server_seq'), '500',
        reason: 'el pull completo sí avanza la meta');
    expect(await LocalDb.instance.getMeta('last_sync_error'),
        anyOf(isNull, isEmpty),
        reason: 'la limpieza con pullCompleto es la total '
            'de siempre');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test(
      'G3-04 · incidencias marcadas: bajan ellas, no las '
      'tablas espejo', () async {
    mapaServido = const {
      'sync_borrados': 0,
      'sync_incidencias': 10,
      'sync_incidencias_tipos': 0,
      'sync_incidencias_comentarios': 0,
      'sync_incidencias_fotos': 0,
    };
    await SyncEngine.instance.push();
    expect(_pidio('sync_incidencias'), isTrue,
        reason: 'el mapa marca incidencias (10 > wm 0): '
            'sus bajadas dedicadas corren');
    expect(_pidio('sync_clientes'), isFalse,
        reason: 'las tablas espejo no bajan en la '
            'confirmación ligera');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('G3-05 · borrados marcados: escala al pull completo',
      () async {
    mapaServido = const {
      'sync_borrados': 10,
      'sync_incidencias': 0,
      'sync_incidencias_tipos': 0,
      'sync_incidencias_comentarios': 0,
      'sync_incidencias_fotos': 0,
    };
    await SyncEngine.instance.push();
    expect(_pidio('sync_borrados'), isTrue);
    expect(_pidio('sync_clientes'), isTrue,
        reason: 'las lápidas se movieron: la confirmación '
            'escala al pull completo de hoy en vez de '
            'inventar un atajo para los borrados');
    expect(await LocalDb.instance.getMeta('server_seq'), '500');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
