/// Tests 1.39 (Argón G12-01, residuo de GS-12/M4B-10) — el
/// reloj de holgura QoS de fotos vive en instante real.
///
/// La fusión M4B aplicó el instante real al consumo de
/// vigilancia y NO a este: _opsVaciaDesde se fijaba con
/// ahoraHabana() (hora de pared), se persistía con
/// isoHabana() y la puerta comparaba contra ahoraHabana().
/// El valor restaurado tras un reinicio (un ISO con offset,
/// que tryParse lee como instante real) se comparaba
/// contra un wall-clock en la zona del teléfono: fuera de
/// La Habana la holgura salía corrida por horas.
///
/// Cazadores: (1) el reloj se persiste en UTC (termina en
/// 'Z') y su instante es el real; (2) con la holgura
/// cumplida en instante real (20 min, sin display rápido:
/// fallback de 15), la 'original' grande se reclama y se
/// intenta; (3) control: con 5 min la puerta sigue cerrada
/// y la foto ni se toca. El archivo supera los 512 KB de
/// la vía inmediata para que solo la puerta QoS pueda
/// liberarla.
///
/// Arnés: servidor falso real (patrón GS-03/GS-09);
/// Storage responde 500 para que el intento se queme de
/// forma ordinaria.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/fotos_cola.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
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
    final res = req.response;
    try {
      res.headers.contentType = ContentType.json;
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        await req.drain<void>();
        res.write(jsonEncode(_respuestaAuth()));
      } else if (path.contains('/storage/v1/')) {
        await req.drain<void>();
        res.statusCode = 500;
        res.write('{"message":"fallo de mentira"}');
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
      await File(p.join(dir, 'test_gs12.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

/// Una 'original' de 600 KB: por encima del tope de la vía
/// inmediata (512 KB), solo la puerta QoS puede liberarla.
Future<void> _sembrarOriginal(Directory docs, String op) async {
  final db = await LocalDb.instance.db;
  final archivo = File('${docs.path}/$op-original.webp');
  await archivo.writeAsBytes(List.filled(600 * 1024, 7));
  final ahora = isoHabana(ahoraHabana());
  await db.insert('fotos_cola', {
    'op_uuid': op,
    'tipo': 'original',
    'cliente_id': 401,
    'ruta_local': archivo.path,
    'estado': 'pendiente',
    'intentos': 0,
    'creado_en': ahora,
    'actualizado_en': ahora,
  });
}

Future<Map<String, Object?>?> _filaFoto(String op) async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('fotos_cola',
      columns: ['estado', 'intentos'],
      where: 'op_uuid = ?',
      whereArgs: [op]);
  return rows.isEmpty ? null : rows.first;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_gs12.db';
  late HttpServer server;
  late Directory docs;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    docs = await Directory.systemTemp.createTemp('gs12_docs');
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
    await _bdVacia();
    await Supabase.instance.client.auth.signInWithPassword(
        email: 'pruebabanco@ironbody.gym',
        password: 'clave-falsa-del-arnes');
  });

  test('G12-01 (formato): el reloj de holgura se persiste '
      'como instante real UTC', () async {
    await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 120));
    final meta =
        await LocalDb.instance.getMeta('qos_ops_vacia_desde');
    expect(meta, isNotNull);
    expect(meta, isNotEmpty);
    expect(meta!.endsWith('Z'), isTrue,
        reason: 'antes se persistía la hora de pared '
            'Habana (offset -04:00): $meta');
    final instante = DateTime.parse(meta);
    final delta =
        ahoraUtcReal().difference(instante).inMinutes.abs();
    expect(delta, lessThan(2),
        reason: 'el instante persistido es el real, no '
            'una pared reinterpretada');
  }, timeout: const Timeout(Duration(seconds: 180)));

  test('G12-01 (puerta): con la holgura cumplida en '
      'instante real, la original grande se intenta',
      () async {
    final db = await LocalDb.instance.db;
    await LocalDb.instance.setMeta(
        'qos_ops_vacia_desde',
        ahoraUtcReal()
            .subtract(const Duration(minutes: 20))
            .toIso8601String());
    await LocalDb.instance.setMeta('qos_ultimo_display_rapido', '0');
    await _sembrarOriginal(docs, 'op-g12-abre');
    expect(db, isNotNull);

    await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 180));

    final fila = await _filaFoto('op-g12-abre');
    expect(fila, isNotNull);
    expect(fila!['intentos'], 1,
        reason: 'la puerta juzgó la holgura contra el '
            'instante real restaurado y liberó la original '
            '(el intento contra el Storage en 500 quema '
            'exactamente un intento)');
  }, timeout: const Timeout(Duration(seconds: 240)));

  test('G12-01 (control): con 5 min de holgura la puerta '
      'sigue cerrada y la foto ni se toca', () async {
    await LocalDb.instance.setMeta(
        'qos_ops_vacia_desde',
        ahoraUtcReal()
            .subtract(const Duration(minutes: 5))
            .toIso8601String());
    await LocalDb.instance.setMeta('qos_ultimo_display_rapido', '0');
    await _sembrarOriginal(docs, 'op-g12-cierra');

    await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 180));

    final fila = await _filaFoto('op-g12-cierra');
    expect(fila, isNotNull);
    expect(fila!['intentos'], 0);
    expect(fila['estado'], 'pendiente');
  }, timeout: const Timeout(Duration(seconds: 240)));
}
