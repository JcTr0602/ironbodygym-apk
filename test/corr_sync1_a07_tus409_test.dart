/// SYNC-1 A-07 (auditoría Neon 4, CONFIRMADA): un 409 tras un
/// timeout en el PATCH TUS destruía la subida sin consultar
/// el offset remoto — el chunk «perdido» había aterrizado
/// entero y el conflicto era de offset, no de sesión muerta.
///
/// Servidor TUS falso con semántica real: un PATCH cuyo
/// Upload-Offset no coincide con el offset del servidor
/// recibe 409; el HEAD informa el offset verdadero.
///
/// Caso 1 (recuperación): el primer PATCH (128 KB) aterriza
/// entero pero la respuesta muere (socket destruido). El
/// primer HEAD miente (0, réplica tardía); el reintento a
/// ciegas recibe 409 y el segundo HEAD ya dice la verdad
/// (131072): la subida ADOPTA el offset y termina. Sin el
/// arreglo, el 409 limpiaba las claves y la foto volvía a
/// cero (reintentable con la location borrada).
///
/// Caso 2 (sesión muerta de verdad): PATCH 409 y HEAD 404
/// (-1): las claves SÍ se limpian y la foto queda
/// reintentable — la adopción no convierte una sesión muerta
/// en un bucle.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';
const _dbA07 = 'test_corr_sync1_a07.db';

/// (Upload-Offset, Content-Length) vistos por el servidor.
final List<(String, int)> parches = [];
int _offsetServidor = 0;
int _headLlamadas = 0;
bool _cortarPrimerPatch = true;
bool _yaCorto = false;
bool _sesionMuerta = false;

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
    'app_metadata': {'telegram_id': 0},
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
      'app_metadata': {'telegram_id': 0},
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
        await req.drain<void>();
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(_respuestaAuth()));
        await res.close();
      } else if (req.method == 'POST' &&
          path.contains('/storage/v1/upload/resumable')) {
        await req.drain<void>();
        res.statusCode = 201;
        res.headers.set(
            'location', 'http://127.0.0.1:${server.port}/upload/a07');
        await res.close();
      } else if (req.method == 'HEAD' && path.startsWith('/upload/')) {
        _headLlamadas++;
        if (_sesionMuerta) {
          res.statusCode = 404;
          await res.close();
          return;
        }
        res.statusCode = 200;
        // La PRIMERA consulta miente (réplica tardía: aún
        // dice 0); las siguientes dicen el offset verdadero.
        res.headers.set(
            'upload-offset', _headLlamadas == 1 ? '0' : '$_offsetServidor');
        await res.close();
      } else if (req.method == 'PATCH' && path.startsWith('/upload/')) {
        final offsetHeader = req.headers.value('upload-offset') ?? '?';
        parches.add((offsetHeader, req.contentLength));
        var recibidos = 0;
        await for (final trozo in req) {
          recibidos += trozo.length;
        }
        if (_sesionMuerta || int.tryParse(offsetHeader) != _offsetServidor) {
          // Semántica TUS real: offset distinto ⇒ 409.
          res.statusCode = 409;
          await res.close();
          return;
        }
        _offsetServidor += recibidos;
        if (_cortarPrimerPatch && !_yaCorto) {
          _yaCorto = true;
          // El chunk ATERRIZÓ entero (el offset ya avanzó)
          // pero la respuesta muere: el cliente ve un fallo
          // de transporte, no el 204.
          final socket = await res.detachSocket();
          socket.destroy();
          return;
        }
        res.statusCode = 204;
        res.headers.set('upload-offset', '$_offsetServidor');
        await res.close();
      } else if (req.method == 'GET') {
        res.write('[]');
        await res.close();
      } else if (req.method == 'POST') {
        res.statusCode = 201;
        res.write('[]');
        await res.close();
      } else {
        res.statusCode = 204;
        await res.close();
      }
    } catch (_) {
      try {
        await res.close();
      } catch (_) {}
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
  Future<HttpClientRequest> headUrl(Uri url) =>
      _interno.headUrl(_u(url));
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      _interno.patch(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _interno.patchUrl(_u(url));
}

/// BD hermética entre corridas (con nombre forzado,
/// resetParaTest no borra el archivo: ver corr_sync1_a01).
Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, '$_dbA07$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = _dbA07;
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    server = await _servidorFake();
    HttpOverrides.global = _RedirigirSupabase(server.port);
    await Supabase.initialize(
        url: AppConfig.supabaseUrl,
        publishableKey: 'dummy',
        authOptions:
            const FlutterAuthClientOptions(autoRefreshToken: false));
    await Supabase.instance.client.auth.signInWithPassword(
        email: 'pruebabanco@ironbody.gym', password: 'clave-falsa');
    expect(AuthService().loggedIn, isTrue);
  });

  tearDownAll(() async {
    await server.close(force: true);
    HttpOverrides.global = null;
    LocalDb.nombreArchivoDbForzado = null;
  });

  setUp(() async {
    parches.clear();
    _offsetServidor = 0;
    _headLlamadas = 0;
    _yaCorto = false;
    _cortarPrimerPatch = true;
    _sesionMuerta = false;
    await _bdVacia();
  });

  test(
      'A-07 caso 1: chunk aterrizado con respuesta muerta + '
      '409 al reintentar a ciegas ⇒ se adopta el offset '
      'remoto y la subida TERMINA', () async {
    final bytes = Uint8List.fromList(List.filled(200 * 1024, 7));
    final res = await SyncEngine.instance.subirFotoCola(
      opUuid: 'op-a07',
      tipo: 'display',
      objectPath: 'clientes/9/op-a07_display.webp',
      bytes: bytes,
      claveTusLoc: 'tus_loc_a07',
      claveTusOffset: 'tus_offset_a07',
    );

    expect(res.estado, EstadoSubida.subida,
        reason: 'la foto se completa adoptando el offset del '
            'servidor en vez de morir en el 409');
    expect(parches.map((e) => e.$1).toList(),
        ['0', '0', '${128 * 1024}', '${192 * 1024}'],
        reason: '128 KB cortado → reintento a ciegas (409) → '
            'adopción a 131072 → resto');
    expect(_offsetServidor, 200 * 1024);
  }, timeout: const Timeout(Duration(seconds: 120)));

  test(
      'A-07 caso 2: 409 con la sesión muerta en el servidor '
      '(HEAD 404) ⇒ claves limpias y foto reintentable',
      () async {
    _sesionMuerta = true;
    _cortarPrimerPatch = false;
    final bytes = Uint8List.fromList(List.filled(10 * 1024, 7));
    final res = await SyncEngine.instance.subirFotoCola(
      opUuid: 'op-a07b',
      tipo: 'display',
      objectPath: 'clientes/9/op-a07b_display.webp',
      bytes: bytes,
      claveTusLoc: 'tus_loc_a07b',
      claveTusOffset: 'tus_offset_a07b',
    );

    expect(res.estado, EstadoSubida.reintentable);
    final loc = await LocalDb.instance.getMeta('tus_loc_a07b');
    expect(loc ?? '', isEmpty,
        reason: 'con la sesión probadamente muerta (-1) las '
            'claves SÍ se limpian: el próximo ciclo crea una '
            'sesión nueva en vez de insistir contra la muerta');
  }, timeout: const Timeout(Duration(seconds: 120)));
}
