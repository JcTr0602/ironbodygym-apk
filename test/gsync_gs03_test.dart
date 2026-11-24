/// Tests 1.39 (Argón GSYNC-TOTAL GS-03, patas 2 y 4) — la
/// sesión muerta deja de disfrazarse de fallo ordinario.
///
/// Pata 2: los catch de push y del bucle de pull de run()
/// tragaban SessionExpired (y el push también _CicloSinLock)
/// como fallos genéricos: la corrida seguía como zombi
/// (barrido, perfil, pull) y el `on SessionExpired` exterior
/// quedaba inalcanzable. Cazador: con el POST de subida en
/// 401, run() cierra por la vía de sesión y NO sale ni una
/// petición de bajada ni de barrido tras el 401.
///
/// Pata 4: subirFotoCola convertía SessionExpired en
/// EstadoSubida.reintentable y procesarCola quemaba un
/// intento por foto contra la sesión muerta hasta el
/// 'error'. Con EstadoSubida.sesionExpirada, la cola aborta
/// el ciclo con los intentos intactos.
///
/// Arnés: servidor falso real (patrón de argon_m4a_01 /
/// argon_m4a_10); ninguna petición sale de la máquina.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/fotos_cola.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

/// Peticiones vistas por el servidor falso ('METODO path').
final List<String> peticiones = [];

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
      } else if (path.contains('/storage/v1/')) {
        // Storage siempre 401: la sesión está muerta para
        // cualquier subida (TUS y PUT simple).
        await req.drain<void>();
        res.statusCode = 401;
        res.write('{"message":"no autorizado"}');
      } else if (req.method == 'POST' &&
          path.endsWith('/rest/v1/sync_ops')) {
        // La subida de ops también 401 (pata 2).
        await req.drain<void>();
        res.statusCode = 401;
        res.write('{"message":"no autorizado"}');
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
      await File(p.join(dir, 'test_gs03.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_gs03.db';
  late HttpServer server;
  late Directory docs;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    docs = await Directory.systemTemp.createTemp('gs03_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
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
    try {
      await docs.delete(recursive: true);
    } catch (_) {}
  });

  setUp(() async {
    peticiones.clear();
    await _bdVacia();
    // La sesión muerta de un test cierra la sesión de
    // Supabase (_sesionVencida → signOut): cada test vuelve
    // a entrar contra el servidor falso para partir de una
    // sesión viva que el 401 pueda matar de verdad.
    await Supabase.instance.client.auth.signInWithPassword(
        email: 'pruebabanco@ironbody.gym',
        password: 'clave-falsa-del-arnes');
  });

  test('GS-03 pata 4 (motor): subirFotoCola con 401 devuelve '
      'sesionExpirada, no reintentable', () async {
    final res = await SyncEngine.instance.subirFotoCola(
      opUuid: 'op-gs03-motor',
      tipo: 'display',
      objectPath: 'clientes/401/op-gs03-motor_display.webp',
      bytes: Uint8List.fromList(List.filled(2048, 7)),
      claveTusLoc: 'tus_loc_gs03_motor',
      claveTusOffset: 'tus_offset_gs03_motor',
      debePausarPorCobro: () async => false,
    );
    expect(res.estado, EstadoSubida.sesionExpirada,
        reason: 'con reintentable, la cola quemaba un '
            'intento por foto contra la sesión muerta');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('GS-03 pata 4 (cola): procesarCola aborta el ciclo '
      'con la sesión muerta y NO quema intentos de ninguna '
      'foto', () async {
    final db = await LocalDb.instance.db;
    final ahora = isoHabana(ahoraHabana());
    for (final op in ['op-gs03-a', 'op-gs03-b']) {
      final archivo = File('${docs.path}/$op-display.webp');
      await archivo.writeAsBytes(List.filled(2048, 7));
      await db.insert('fotos_cola', {
        'op_uuid': op,
        'tipo': 'display',
        'cliente_id': 401,
        'ruta_local': archivo.path,
        'estado': 'pendiente',
        'intentos': 0,
        'creado_en': ahora,
        'actualizado_en': ahora,
      });
    }

    final subidas = await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 120));
    expect(subidas, 0);

    final filas = await db.query('fotos_cola',
        columns: ['op_uuid', 'estado', 'intentos'],
        orderBy: 'op_uuid ASC');
    expect(filas, hasLength(2));
    for (final f in filas) {
      expect(f['estado'], 'pendiente',
          reason: '${f['op_uuid']}: la sesión muerta no es '
              'un fallo de la foto');
      expect(f['intentos'], 0,
          reason: '${f['op_uuid']}: sin la corrección, cada '
              'foto quemaba un intento por ciclo contra la '
              'sesión muerta hasta caer a error');
    }
  }, timeout: const Timeout(Duration(seconds: 180)));

  test('GS-03 pata 2: run() con el push en 401 cierra por '
      'sesión y no corre ni barrido ni pull (ciclo zombi)',
      () async {
    await LocalDb.instance.queueOp(
      opUuid: 'op-gs03-push',
      tipo: 'inscribir',
      payload: {'nombre': 'Cliente GS03', 'periodo': 'mensual'},
    );
    peticiones.clear();

    final r = await SyncEngine.instance
        .run()
        .timeout(const Duration(seconds: 180));
    expect(r.error, contains('sesión venció'),
        reason: 'la corrida cierra por la vía de sesión '
            'del on SessionExpired exterior');

    final i401 = peticiones.indexWhere((x) =>
        x.startsWith('POST') && x.contains('/rest/v1/sync_ops'));
    expect(i401, greaterThanOrEqualTo(0),
        reason: 'el push salió y el servidor lo rechazó 401');
    final despues = peticiones.sublist(i401 + 1);
    expect(
        despues.where((x) => x.startsWith('GET')), isEmpty,
        reason: 'tras el 401 no corre NINGUNA lectura: ni el '
            'barrido de confirmación ni la pierna de pull; '
            'sin la corrección, el catch genérico tragaba la '
            'sesión y el ciclo seguía como zombi. '
            'Peticiones tras el 401: $despues');
  }, timeout: const Timeout(Duration(seconds: 240)));
}
