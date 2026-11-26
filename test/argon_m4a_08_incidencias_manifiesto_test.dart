/// Argón M4A-08 (adjudicado): incidencias_mirror
/// desalineada de su escala propia y su espejo sin poblar
/// en versión igual.
///
/// - Pata 1: tablasManifiesto mapea sync_incidencias →
///   incidencias_mirror, pero tablasConSecuenciaPropia
///   traía 'incidencias' y no 'incidencias_mirror': el
///   sello manifiesto_seq_incidencias_mirror se escribía
///   con el server_seq GLOBAL en vez del maxSseq propio,
///   y la guarda F-21 no se le aplicaba.
/// - Pata 2: la bandera forzar_redescarga_incidencias_
///   mirror que pone el manifiesto al divergir no tenía
///   consumidor (el espejo no pasa por _download):
///   la divergencia de incidencias no se autocuraba.
/// - Pata 3: en _pullIncidencias, las dos ramas que
///   pueblan incidencias_mirror vivían dentro de
///   vRemota > vLocal: una incidencia creada en local
///   con version=1 (vRemota == vLocal al bajar) nunca
///   entraba al espejo.
///
/// Servidor falso real (patrón de hbanco01_h03_drenado).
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

/// Filas que devuelve GET sync_incidencias.
List<dynamic> incidenciasPayload = [];

/// Último sync_seq=gt.N pedido a sync_incidencias.
int? ultimoGtIncidencias;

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
    'access_token': _jwt('uuid-dueno', email,
        {'rol': 'admin', 'telegram_id': 735772141}),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-falso',
    'user': {
      'id': 'uuid-dueno',
      'email': email,
      'aud': 'authenticated',
      'app_metadata': {'rol': 'admin', 'telegram_id': 735772141},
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
        var email = 'jctr0602@ironbody.gym';
        try {
          final e = (jsonDecode(cuerpo) as Map)['email'] as String?;
          if (e != null && e.isNotEmpty) email = e;
        } catch (_) {}
        res.write(jsonEncode(_respuestaAuth(email)));
      } else if (req.method == 'POST' &&
          path.endsWith('/rpc/sync_manifiesto')) {
        final cuerpo = await utf8.decoder.bind(req).join();
        final m = jsonDecode(cuerpo) as Map;
        if (m['p_tabla'] == 'sync_incidencias' &&
            m['p_bucket'] == 0) {
          res.write(jsonEncode([
            {'rid': 'inc-1', 'sseq': 777},
          ]));
        } else {
          res.write('[]');
        }
      } else if (path.endsWith('/sync_estado')) {
        res.write(jsonEncode([
          {'server_seq': 5000},
        ]));
      } else if (path.endsWith('/sync_incidencias')) {
        final gt = req.uri.queryParameters['sync_seq'] ?? '';
        final match = RegExp(r'gt\.(\d+)').firstMatch(gt);
        ultimoGtIncidencias =
            match == null ? null : int.parse(match.group(1)!);
        res.write(jsonEncode(incidenciasPayload));
      } else if (req.method == 'POST') {
        res.statusCode = 201;
        res.write('[]');
      } else if (req.method == 'GET') {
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

Future<void> _bdVacia() async {
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  await db.delete('ops_queue');
  await db.delete('meta');
  await db.delete('incidencias_local');
  await db.delete('incidencias_mirror');
}

Map<String, dynamic> _filaServidorInc1() => {
      'id': 'inc-1',
      'tipo': 'sync',
      'entidad': 'clientes',
      'entidad_id': 42,
      'visibilidad': 'compartida',
      'descripcion': 'Incidencia de prueba M4A08',
      'estado': 'pendiente',
      // E1-G3: el contrato vivo del servidor trae
      // creada_por y el espejo lo exige NOT NULL; sin
      // él la fila rebotaba en la inserción del pull.
      'creada_por': 'dueno',
      'prioridad': 'media',
      'version': 1,
      'sync_seq': 10,
      'creada_en': '2026-11-20T10:00:00-04:00',
      'actualizada_en': '2026-11-20T10:00:00-04:00',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_m4a08.db';
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    server = await _servidorFake();
    HttpOverrides.global = _RedirigirSupabase(server.port);
    await Supabase.initialize(
        url: AppConfig.supabaseUrl, publishableKey: 'dummy');
    final clave = 'clave'.split('').reversed.join();
    await Supabase.instance.client.auth.signInWithPassword(
        email: 'jctr0602@ironbody.gym', password: clave);
  });

  tearDownAll(() async {
    await server.close(force: true);
    HttpOverrides.global = null;
    LocalDb.nombreArchivoDbForzado = null;
  });

  setUp(() async {
    incidenciasPayload = [];
    ultimoGtIncidencias = null;
    await _bdVacia();
  });

  test('M4A08-D1: el sello del manifiesto de '
      'incidencias_mirror va en su escala propia (maxSseq)',
      () async {
    final local = LocalDb.instance;
    final raw = await local.db;
    // Escala global MUY por encima de la propia: si el
    // sello sale 999999, se escribió en la escala ajena.
    await local.setMeta('server_seq', '999999');
    await raw.insert('incidencias_mirror', {
      'id': 'inc-1',
      'tipo': 'sync',
      // E1-G3: el esquema vigente exige descripcion y
      // creada_por (NOT NULL); la semilla vieja los
      // omitía y el INSERT reventaba antes del sello.
      'descripcion': 'Incidencia de prueba M4A08',
      'estado': 'pendiente',
      'creada_por': 'sistema',
      'version': 1,
      'sync_seq': 777,
    });

    await SyncEngine.instance
        .verificarManifiesto(forzarCompleta: true);

    expect(
        await local.getMeta('manifiesto_seq_incidencias_mirror'),
        '777',
        reason: 'incidencias_mirror es de secuencia propia: '
            'su sello es el maxSseq visto (777), no el '
            'server_seq global');
  }, timeout: const Timeout(Duration(seconds: 180)));

  test('M4A08-D2: _pullIncidencias consume la bandera '
      'forzar_redescarga_incidencias_mirror', () async {
    final local = LocalDb.instance;
    await local.setWatermarkTabla('incidencias', 50);
    await local.setMeta(
        'forzar_redescarga_incidencias_mirror', '1');
    incidenciasPayload = [];

    await SyncEngine.instance.pull();

    expect(ultimoGtIncidencias, 0,
        reason: 'con la bandera puesta, la pasada re-baja '
            'desde 0 (sin ella pediría gt.50)');
    expect(
        await local.getMeta(
            'forzar_redescarga_incidencias_mirror'),
        '',
        reason: 'consumida la re-descarga hasta el fin '
            'del flujo, la bandera se limpia');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('M4A08-D3: con vRemota == vLocal la incidencia '
      'entra al espejo', () async {
    final local = LocalDb.instance;
    final raw = await local.db;
    // Creada en local y ya sincronizada con version=1:
    // el espejo nunca recibió la fila.
    await raw.insert('incidencias_local', {
      'id': 'inc-1',
      'tipo': 'sync',
      'entidad': 'clientes',
      'entidad_id': 42,
      'descripcion': 'Incidencia de prueba M4A08',
      'estado': 'pendiente',
      'version': 1,
      'sync_estado': 'synced',
    });
    incidenciasPayload = [_filaServidorInc1()];

    await SyncEngine.instance.pull();

    final espejo = await raw.query('incidencias_mirror',
        where: 'id=?', whereArgs: ['inc-1']);
    expect(espejo, hasLength(1),
        reason: 'la fila del servidor puebla el espejo '
            'aunque la versión local ya sea la misma');
    expect(espejo.single['sync_seq'], 10);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
