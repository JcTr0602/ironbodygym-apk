/// Tests 1.39 (Argón GSYNC-TOTAL GS-07, piezas i y ii) —
/// el rol manda en las banderas de re-descarga y la tabla
/// caída persistente no pierde su error.
///
/// Pieza (i): bajadaCompleta() marcaba forzar_redescarga_*
/// para TODAS las tablas sin filtrar por rol: en un
/// teléfono de entrenador, las prohibidas nunca se
/// descargan ni consumen la bandera, y capturarAtascos las
/// contaba en crudo — «tablas desfasadas» eternas en
/// Reparar. Cazador: como entrenador, ninguna bandera de
/// tabla prohibida nace ni cuenta.
///
/// Pieza (ii): pull() limpiaba el error de la pierna de
/// bajada en su rama de éxito sin consultar la caída
/// persistente (run() sí la consultaba): una tabla caída
/// señalada perdía su error persistido al primer pull
/// limpio de los 2 min. Cazador: con pagos en 403 sostenido
/// (≥3 ciclos, con watermark), el pull «limpio» NO retira
/// el error de bajada; sin caída, sí lo retira (control).
///
/// La pieza (iii) — estadoSaludSync con tablas sin leer —
/// la cerró el Nº100 de la oleada de Gestión en
/// corr139-oleada (verificado por marcadores); no se
/// duplica aquí.
///
/// Arnés: servidor falso real (patrón de argon_m4a_01).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/reparar_sync.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

/// GET a sync_pagos responde 403 (sin permiso sostenido).
bool pagos403 = false;

String _jwt(String email) {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  final payload = jsonEncode({
    'exp': exp,
    'sub': '73a223cb-1dc8-42a8-85a2-33e8ee18d1b0',
    'email': email,
    'aud': 'authenticated',
    'role': 'authenticated',
    'app_metadata': {'telegram_id': -1003},
    'user_metadata': <String, dynamic>{},
  });
  return '${b64('{"alg":"HS256","typ":"JWT"}')}.${b64(payload)}.firma';
}

Map<String, dynamic> _respuestaAuth(String email) {
  return {
    'access_token': _jwt(email),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-falso',
    'user': {
      'id': '73a223cb-1dc8-42a8-85a2-33e8ee18d1b0',
      'email': email,
      'aud': 'authenticated',
      'app_metadata': {'telegram_id': -1003},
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
      res.headers.contentType = ContentType.json;
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        final cuerpo = await utf8.decoder.bind(req).join();
        var email = 'pruebabanco@ironbody.gym';
        try {
          final e = (jsonDecode(cuerpo) as Map)['email'] as String?;
          if (e != null && e.isNotEmpty) email = e;
        } catch (_) {}
        res.write(jsonEncode(_respuestaAuth(email)));
      } else if (req.method == 'GET' &&
          path.endsWith('/rest/v1/sync_pagos') &&
          pagos403) {
        await req.drain<void>();
        res.statusCode = 403;
        res.write('{"message":"sin permiso"}');
      } else if (req.method == 'GET' &&
          path.endsWith('/rest/v1/sync_estado')) {
        res.write(jsonEncode([
          {
            'id': 1,
            'server_seq': 500,
            'ajustes': <String, dynamic>{},
            'usuarios': [],
            'actividad': [],
          }
        ]));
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
  Future<HttpClientRequest> headUrl(Uri url) => _interno.headUrl(_u(url));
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
      await File(p.join(dir, 'test_gs07.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

const _prohibidas = [
  'servicio_lotes',
  'servicio_compras',
  'espejo_entregas_efectivo',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_gs07.db';
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    server = await _servidorFake();
    HttpOverrides.global = _RedirigirSupabase(server.port);
    await Supabase.initialize(
        url: AppConfig.supabaseUrl, publishableKey: 'dummy');
    // Sesión de ENTRENADOR (Prueba Banco): ni admin ni dueño.
    await Supabase.instance.client.auth.signInWithPassword(
        email: 'pruebabanco@ironbody.gym',
        password: 'clave-falsa-del-arnes');
  });

  tearDownAll(() async {
    await server.close(force: true);
    HttpOverrides.global = null;
    LocalDb.nombreArchivoDbForzado = null;
  });

  setUp(() async {
    pagos403 = false;
    await _bdVacia();
  });

  test('GS-07 i: bajadaCompleta de un entrenador no marca '
      'las tablas prohibidas de su rol', () async {
    final db = LocalDb.instance;
    final res = await SyncEngine.instance
        .bajadaCompleta()
        .timeout(const Duration(seconds: 180));

    final banderas = await db.metasConPrefijo('forzar_redescarga_');
    for (final t in _prohibidas) {
      expect(banderas, isNot(contains('forzar_redescarga_$t')),
          reason: 'la bandera de $t nunca se consume en un '
              'teléfono de entrenador: nacería «desfasada» '
              'eterna');
      expect(res.tablasPendientes, isNot(contains(t)));
    }
  }, timeout: const Timeout(Duration(seconds: 240)));

  test('GS-07 i: capturarAtascos solo cuenta las banderas '
      'de las tablas del rol', () async {
    final db = LocalDb.instance;
    await db.setMeta('forzar_redescarga_servicio_lotes', '1');
    await db.setMeta('forzar_redescarga_clientes', '1');

    final foto = await capturarAtascos();
    expect(foto.tablasPorRedescargar, 1,
        reason: 'solo clientes cuenta para el entrenador; '
            'la heredada de servicio_lotes no pinta un '
            'desfase eterno');
  });

  test('GS-07 ii: con una tabla en caída persistente, el '
      'pull limpio NO retira el error de la pierna de bajada',
      () async {
    final db = LocalDb.instance;
    await db.setMeta('wm_pagos', '10');
    await db.setMeta('wm_pagos_sin_permiso', '1');
    await db.setMeta('wm_pagos_sin_permiso_ciclos', '3');
    await db.setMeta('last_sync_error', 'bajada_incompleta');
    await db.setMeta('last_sync_error_pierna', 'bajada');
    pagos403 = true;

    await SyncEngine.instance
        .pull()
        .timeout(const Duration(seconds: 180));

    expect(await db.getMeta('last_sync_error'), 'bajada_incompleta',
        reason: 'la tabla caída sigue caída tras el pull: '
            'su error persistido no se borra');
  }, timeout: const Timeout(Duration(seconds: 240)));

  test('GS-07 ii (control): sin caída persistente, el pull '
      'limpio sí retira el error de bajada', () async {
    final db = LocalDb.instance;
    await db.setMeta('last_sync_error', 'bajada_incompleta');
    await db.setMeta('last_sync_error_pierna', 'bajada');

    await SyncEngine.instance
        .pull()
        .timeout(const Duration(seconds: 180));

    final err = await db.getMeta('last_sync_error');
    expect(err == null || err.isEmpty, isTrue,
        reason: 'la simetría de limpieza de la 1.33 sigue '
            'viva cuando no hay tabla caída');
  }, timeout: const Timeout(Duration(seconds: 240)));
}
