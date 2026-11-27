/// FOTO-IMPL-2 (adjudicación del frente Fotos, §1(b) y §1(f)):
/// transporte TUS con chunk adaptativo A LA BAJA y medición
/// solo en el PATCH.
///
/// Servidor TUS falso real (patrón de argon_m4a_10):
/// - Un PATCH que corta el socket baja el chunk a la mitad
///   ANTES de reintentar sobre el mismo offset.
/// - Dos PATCH consecutivos rápidos (≥12 KB/s) suben un
///   peldaño de vuelta.
/// - La medición acreditada en el resultado excluye la
///   creación de la sesión (el servidor la retrasa 2 s a
///   propósito: si el reloj la envolviera, msPatch lo diría).
///
/// Secuencia esperada con 200 KB y sin medición previa
/// (chunk inicial = techo 128 KB):
///   PATCH 128 KB → socket cortado
///   PATCH  64 KB @ offset 0      (degradación antes de reintentar)
///   PATCH  64 KB @ offset 65536  (2º rápido seguido → peldaño arriba)
///   PATCH  72 KB @ offset 131072 (el resto, con chunk ya en 128 KB;
///                                 si siguiera en 64 KB serían 64+8 KB)
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/fotos_qos.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

/// PATCH vistos por el servidor: (Upload-Offset, Content-Length).
final List<(String, int)> parches = [];
int _offsetServidor = 0;
bool _cortarPrimerPatch = true;
bool _yaCorto = false;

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
    'access_token': _jwt(
        '73a223cb-1dc8-42a8-85a2-33e8ee18d1b0', email, {'telegram_id': 0}),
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

Future<HttpServer> _servidorFake() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final path = req.uri.path;
    final res = req.response;
    try {
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        res.headers.contentType = ContentType.json;
        final cuerpo = await utf8.decoder.bind(req).join();
        var email = 'pruebabanco@ironbody.gym';
        try {
          final e = (jsonDecode(cuerpo) as Map)['email'] as String?;
          if (e != null && e.isNotEmpty) email = e;
        } catch (_) {}
        res.write(jsonEncode(_respuestaAuth(email)));
        await res.close();
      } else if (req.method == 'POST' &&
          path.contains('/storage/v1/upload/resumable')) {
        await req.drain<void>();
        // La creación tarda 2 s A PROPÓSITO: la medición
        // solo-PATCH no debe acreditar este tiempo.
        await Future<void>.delayed(const Duration(seconds: 2));
        res.statusCode = 201;
        res.headers.set('location',
            'http://127.0.0.1:${server.port}/upload/foto-impl2');
        await res.close();
      } else if (req.method == 'HEAD' && path.startsWith('/upload/')) {
        res.statusCode = 200;
        res.headers.set('upload-offset', '$_offsetServidor');
        await res.close();
      } else if (req.method == 'PATCH' && path.startsWith('/upload/')) {
        parches.add((
          req.headers.value('upload-offset') ?? '?',
          req.contentLength,
        ));
        if (_cortarPrimerPatch && !_yaCorto) {
          _yaCorto = true;
          // Socket cortado a mitad del primer PATCH.
          final socket = await res.detachSocket();
          socket.destroy();
          return;
        }
        var recibidos = 0;
        await for (final trozo in req) {
          recibidos += trozo.length;
        }
        _offsetServidor += recibidos;
        res.statusCode = 204;
        res.headers.set('upload-offset', '$_offsetServidor');
        await res.close();
      } else if (req.method == 'POST') {
        res.statusCode = 201;
        res.write('[]');
        await res.close();
      } else if (req.method == 'GET') {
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_foto_impl2.db';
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
        email: 'pruebabanco@ironbody.gym', password: clave);
  });

  tearDownAll(() async {
    await server.close(force: true);
    HttpOverrides.global = null;
    LocalDb.nombreArchivoDbForzado = null;
  });

  setUp(() async {
    await LocalDb.resetParaTest();
    parches.clear();
    _offsetServidor = 0;
    _yaCorto = false;
    _cortarPrimerPatch = true;
  });

  group('escalera pura', () {
    test('inicial según la última velocidad solo-PATCH', () {
      expect(EscaleraChunkFoto.inicial(null), 128 * 1024);
      expect(EscaleraChunkFoto.inicial(20 * 1024), 128 * 1024);
      expect(EscaleraChunkFoto.inicial(10 * 1024), 128 * 1024);
      expect(EscaleraChunkFoto.inicial(7 * 1024), 64 * 1024);
      expect(EscaleraChunkFoto.inicial(5 * 1024), 64 * 1024);
      expect(EscaleraChunkFoto.inicial(2.5 * 1024), 32 * 1024);
    });

    test('degradación a la mitad con piso de 32 KB', () {
      expect(EscaleraChunkFoto.trasFallo(128 * 1024), 64 * 1024);
      expect(EscaleraChunkFoto.trasFallo(64 * 1024), 32 * 1024);
      expect(EscaleraChunkFoto.trasFallo(32 * 1024), 32 * 1024);
    });

    test('recuperación por peldaños hasta el techo', () {
      expect(EscaleraChunkFoto.trasRecuperacion(32 * 1024), 64 * 1024);
      expect(EscaleraChunkFoto.trasRecuperacion(64 * 1024), 128 * 1024);
      expect(EscaleraChunkFoto.trasRecuperacion(128 * 1024), 128 * 1024);
    });

    test('fallos que degradan: timeout y socket; otros, no', () {
      expect(esFalloQueDegradaChunk(TimeoutException('x')), isTrue);
      expect(
          esFalloQueDegradaChunk(const SocketException('x')), isTrue);
      expect(esFalloQueDegradaChunk(StateError('x')), isFalse);
    });

    test('la señal QoS consume la velocidad solo-PATCH', () {
      expect(chunkDisplayRapidoMedido(null), isFalse);
      expect(chunkDisplayRapidoMedido(30 * 1024), isTrue);
      expect(chunkDisplayRapidoMedido(8.5 * 1024), isFalse);
    });
  });

  test('corte de socket ⇒ chunk a la mitad sobre el mismo offset; '
      '2 PATCH rápidos ⇒ peldaño arriba; la medición excluye la '
      'creación de la sesión', () async {
    final bytes = Uint8List.fromList(List.filled(200 * 1024, 7));
    final res = await SyncEngine.instance.subirFotoCola(
      opUuid: 'op-impl2',
      tipo: 'display',
      objectPath: 'clientes/9/op-impl2_display.webp',
      bytes: bytes,
      claveTusLoc: 'tus_loc_impl2',
      claveTusOffset: 'tus_offset_impl2',
    );

    expect(res.estado, EstadoSubida.subida);
    expect(parches.map((p) => p.$2).toList(),
        [128 * 1024, 64 * 1024, 64 * 1024, 200 * 1024 - 128 * 1024],
        reason: '128 KB cortado → 64 KB → 64 KB → resto con el '
            'chunk ya recuperado a 128 KB');
    expect(parches[1].$1, '0',
        reason: 'el reintento tras el corte va sobre el MISMO '
            'offset, con el chunk ya a la mitad');
    expect(parches[2].$1, '${64 * 1024}');
    expect(parches[3].$1, '${128 * 1024}');
    // Medición solo-PATCH: todos los bytes confirmados…
    expect(res.bytesPatchConfirmados, 200 * 1024);
    // …y el tiempo NO incluye los 2 s de la creación de la
    // sesión (si el reloj envolviera la llamada, msPatch ≥ 2000).
    expect(res.msPatch, lessThan(1500),
        reason: 'la creación de la sesión queda fuera de la '
            'medición (causa C3 del informe 139)');
    expect(res.velocidadPatchBytesPorSeg, isNotNull);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
