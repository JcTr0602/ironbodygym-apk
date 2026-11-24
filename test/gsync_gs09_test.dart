/// Tests 1.39 (Argón GSYNC-TOTAL GS-09 b y a) — el FTS
/// sale con el espejo y el manifiesto de Reparar no corre
/// solapado.
///
/// (b) borrarEspejosConfirmados borraba las filas
/// confirmadas y reseteaba watermarks en una transacción
/// pero NO tocaba clientes_fts (deleteMirror sí lo
/// mantiene por fila): tras un resync con el pull
/// fallando, clientes quedaba vacío y el índice conservaba
/// nombres y teléfonos de la sesión anterior.
///
/// (a) ejecutarReparacion llamaba comprobarManifiestoAhora
/// fuera del candado del ciclo: solapado con un pull en
/// vuelo, la foto del manifiesto podía declarar una
/// divergencia falsa. La vía de Reparar ahora toma el
/// candado (comprobarManifiestoParaReparar): con un ciclo
/// en curso devuelve -1 (no concluyente) y no sale ni una
/// llamada a la RPC.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

final List<String> peticiones = [];

/// Retardo de las respuestas GET del servidor falso (para
/// mantener un ciclo en vuelo mientras se pide el candado).
Duration retardoGet = Duration.zero;

String _jwt() {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  final payload = jsonEncode({
    'exp': exp,
    'sub': '73a223cb-1dc8-42a8-85a2-33e8ee18d1b0',
    'email': 'pruebabanco@ironbody.gym',
    'aud': 'authenticated',
    'role': 'authenticated',
    'app_metadata': {'telegram_id': -1003},
    'user_metadata': <String, dynamic>{},
  });
  return '${b64('{"alg":"HS256","typ":"JWT"}')}.${b64(payload)}.firma';
}

Map<String, dynamic> _respuestaAuth() {
  return {
    'access_token': _jwt(),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-falso',
    'user': {
      'id': '73a223cb-1dc8-42a8-85a2-33e8ee18d1b0',
      'email': 'pruebabanco@ironbody.gym',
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
    peticiones.add('${req.method} $path');
    final res = req.response;
    try {
      res.headers.contentType = ContentType.json;
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        await req.drain<void>();
        res.write(jsonEncode(_respuestaAuth()));
      } else if (req.method == 'GET' &&
          path.endsWith('/rest/v1/sync_estado')) {
        if (retardoGet > Duration.zero) {
          await Future.delayed(retardoGet);
        }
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
        if (retardoGet > Duration.zero) {
          await Future.delayed(retardoGet);
        }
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
      await File(p.join(dir, 'test_gs09.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_gs09.db';
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    server = await _servidorFake();
    HttpOverrides.global = _RedirigirSupabase(server.port);
    await Supabase.initialize(
        url: AppConfig.supabaseUrl, publishableKey: 'dummy');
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
    peticiones.clear();
    retardoGet = Duration.zero;
    await _bdVacia();
  });

  test('GS-09b: borrarEspejosConfirmados también vacía '
      'el FTS de los clientes borrados (y solo el suyo)',
      () async {
    final db = await LocalDb.instance.db;
    // Dos clientes confirmados por el servidor y uno
    // optimista local (sync_seq 0: no se toca).
    await db.insert('clientes', {
      'id': 501,
      'data': jsonEncode({'nombre': 'Ana Confirmada'}),
      'sync_seq': 10,
    });
    await db.insert('clientes', {
      'id': 502,
      'data': jsonEncode({'nombre': 'Beto Confirmado'}),
      'sync_seq': 11,
    });
    await db.insert('clientes', {
      'id': 503,
      'data': jsonEncode({'nombre': 'Coco Optimista'}),
      'sync_seq': 0,
    });
    for (final (id, nombre) in [
      (501, 'ana confirmada'),
      (502, 'beto confirmado'),
      (503, 'coco optimista'),
    ]) {
      await db.insert('clientes_fts', {
        'nombre_norm': nombre,
        'telefonos': '',
        'id': id,
      });
    }

    final res =
        await LocalDb.instance.borrarEspejosConfirmados(['clientes']);
    expect(res.fallos, isEmpty);
    expect(res.borradas, 2);

    final espejo = await db.query('clientes', columns: ['id']);
    expect(espejo.map((r) => r['id']), [503],
        reason: 'el optimista local no se toca');
    final fts = await db.rawQuery('SELECT id FROM clientes_fts');
    expect(fts.map((r) => r['id']), [503],
        reason: 'el índice no conserva nombres de clientes '
            'que ya no están en el espejo');
  });

  test('GS-09a: con un ciclo en vuelo, la comprobación '
      'de Reparar no corre solapada (devuelve -1 y no '
      'sale ni una llamada al manifiesto)', () async {
    retardoGet = const Duration(seconds: 3);
    // Un ciclo completo en vuelo contra el servidor lento.
    final ciclo = SyncEngine.instance
        .run()
        .timeout(const Duration(seconds: 300));
    // Dar tiempo a que el ciclo tome el candado y entre
    // en sus descargas.
    await Future.delayed(const Duration(milliseconds: 800));
    peticiones.clear();

    final divergentes = await SyncEngine.instance
        .comprobarManifiestoParaReparar()
        .timeout(const Duration(seconds: 60));
    expect(divergentes, -1,
        reason: 'candado tomado = no concluyente, nunca '
            'una foto solapada del manifiesto');
    expect(
        peticiones.where((x) => x.contains('sync_manifiesto')),
        isEmpty,
        reason: 'ni una llamada a la RPC salió mientras '
            'el ciclo corría');

    retardoGet = Duration.zero;
    await ciclo;
  }, timeout: const Timeout(Duration(seconds: 360)));
}
