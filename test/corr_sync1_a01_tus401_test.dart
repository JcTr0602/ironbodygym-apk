/// SYNC-1 A-01 (auditoría Neon 4, CONFIRMADA): un 401 crudo en
/// el bucle PATCH de la subida TUS lanzaba SessionExpired y
/// expulsaba al login en mitad del turno cuando el refresco
/// del JWT fallaba POR RED.
///
/// Contrato que prueba este archivo:
/// - El PATCH responde 401 y el refresco muere por transporte
///   (socket destruido en /auth/v1/token?grant_type=
///   refresh_token): _reqAuth devuelve el 401 original (es su
///   contrato: sin refresco posible no hay vencimiento real) y
///   la subida TUS lo trata como REINTENTABLE: la sesión sigue
///   viva, el aviso de sesión vencida NO se dispara y las
///   claves TUS (location/offset) quedan conservadas para
///   reanudar en el próximo ciclo.
/// - El cierre de sesión real sigue dependiendo SOLO de
///   _reqAuth (refresco logrado + reintento 401); ese camino
///   lo cubren argon_m4a_10 y oleada2_fase2_sesion_muerta.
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

const _dbA01 = 'test_corr_sync1_a01.db';

/// BD hermética entre corridas: con nombre forzado,
/// resetParaTest NO borra el archivo (localdb.dart) y la
/// location TUS de una corrida anterior sobreviviría
/// apuntando al puerto ya muerto del servidor anterior —
/// el mismo borrado manual que hace fluidez_e2.
Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, '$_dbA01$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<HttpServer> _servidorFake() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final path = req.uri.path;
    final res = req.response;
    try {
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        final grant = req.uri.queryParameters['grant_type'] ?? '';
        if (grant == 'refresh_token') {
          // El refresco muere POR RED: socket destruido a
          // mitad de la petición (la torre cayó), sin
          // respuesta HTTP alguna.
          final socket = await res.detachSocket();
          socket.destroy();
          return;
        }
        await req.drain<void>();
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(_respuestaAuth()));
        await res.close();
      } else if (req.method == 'POST' &&
          path.contains('/storage/v1/upload/resumable')) {
        await req.drain<void>();
        res.statusCode = 201;
        res.headers.set(
            'location', 'http://127.0.0.1:${server.port}/upload/a01');
        await res.close();
      } else if (req.method == 'HEAD' && path.startsWith('/upload/')) {
        res.statusCode = 200;
        res.headers.set('upload-offset', '0');
        await res.close();
      } else if (req.method == 'PATCH' && path.startsWith('/upload/')) {
        await req.drain<void>();
        // 401 CRUDO: el access token fue rechazado y (ver la
        // rama de refresco) no hay forma de renovarlo ahora.
        res.statusCode = 401;
        res.write(jsonEncode({'message': 'JWT expired'}));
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = _dbA01;
  late HttpServer server;
  var avisoSesionVencida = false;
  // Errores que gotrue entrega a su stream de auth durante el
  // test (ver el bloque vigilado de setUpAll).
  final erroresStreamAuth = <Object>[];

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    server = await _servidorFake();
    HttpOverrides.global = _RedirigirSupabase(server.port);
    // Inicialización ESPEJO de la app (main.dart): sin
    // auto-refresco de gotrue — con él activo, gotrue dispara
    // su propio refreshSession y su error de transporte cae
    // sin handler sobre el stream de auth, contaminando el
    // test con un fallo asíncrono ajeno a la pieza.
    await Supabase.initialize(
        url: AppConfig.supabaseUrl,
        publishableKey: 'dummy',
        authOptions:
            const FlutterAuthClientOptions(autoRefreshToken: false));
    await Supabase.instance.client.auth.signInWithPassword(
        email: 'pruebabanco@ironbody.gym', password: 'clave-falsa');
    // Zona vigilada para el PRIMER toque de los singletons:
    // ante un refresco caído por red, gotrue CONSERVA la
    // sesión pero emite el error a su stream de auth
    // (notifyException en _doRefresh, por diseño de gotrue
    // 2.27). La suscripción del motor (sync.dart, constructor)
    // no lleva onError: en producción ese error lo absorbe la
    // zona de la app; en el test envenenaría la corrida como
    // fallo asíncrono sin dueño. Registrando la suscripción
    // dentro de esta zona, el error llega a la lista de arriba
    // y el test lo verifica como el ÚNICO error esperado.
    await runZonedGuarded<Future<void>>(() async {
      SyncEngine.instance.onSessionExpired = () {
        avisoSesionVencida = true;
      };
      expect(AuthService().loggedIn, isTrue);
    }, (error, stack) {
      erroresStreamAuth.add(error);
    });
  });

  tearDownAll(() async {
    SyncEngine.instance.onSessionExpired = null;
    await server.close(force: true);
    HttpOverrides.global = null;
    LocalDb.nombreArchivoDbForzado = null;
  });

  setUp(() async {
    avisoSesionVencida = false;
    await _bdVacia();
  });

  test(
      'A-01: PATCH 401 con el refresco caído por red = foto '
      'reintentable; la sesión NO se toca y las claves TUS '
      'quedan conservadas', () async {
    final bytes = Uint8List.fromList(List.filled(10 * 1024, 7));
    final res = await SyncEngine.instance.subirFotoCola(
      opUuid: 'op-a01',
      tipo: 'display',
      objectPath: 'clientes/9/op-a01_display.webp',
      bytes: bytes,
      claveTusLoc: 'tus_loc_a01',
      claveTusOffset: 'tus_offset_a01',
    );

    expect(res.estado, EstadoSubida.reintentable,
        reason: 'un 401 sin refresco posible es un fallo de '
            'red reintentable, no una sesión muerta');
    expect(avisoSesionVencida, isFalse,
        reason: 'el aviso de sesión vencida (expulsión al '
            'login) no debe dispararse');
    expect(AuthService().loggedIn, isTrue,
        reason: 'la sesión local sigue viva');
    final loc = await LocalDb.instance.getMeta('tus_loc_a01');
    expect(loc, isNotNull);
    expect(loc, isNotEmpty,
        reason: 'la location TUS se conserva para reanudar '
            'la subida en el próximo ciclo');
    // El único error asíncrono tolerado es el que gotrue
    // emite a su stream ante el refresco caído por red
    // (AuthRetryableFetchException): es su canal de aviso,
    // no un fallo de la pieza.
    for (final e in erroresStreamAuth) {
      expect(e.toString(), contains('AuthRetryableFetchException'),
          reason: 'error asíncrono inesperado: $e');
    }
  }, timeout: const Timeout(Duration(seconds: 120)));
}
