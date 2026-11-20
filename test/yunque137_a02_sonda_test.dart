/// 1.37 · Y2 Correcciones — A-02 (BAJA, Cluster A / C-1).
///
/// 137-18 dejó la sonda QoS fail-closed SOLO en el bucle
/// TUS: en `_subirFotoSimple` (el PUT de respaldo cuando
/// TUS no está disponible) la sonda iba sin guarda — si
/// lanzaba, la excepción subía por el catch genérico de
/// `subirFotoCola` como `reintentable` (quemando intentos
/// en fotos_cola) y sin dejar AppLog `sonda_qos_fallo`.
///
/// Contrato que fija este test, contra un servidor falso
/// local donde TUS nunca está disponible (POST resumable
/// → 500), de modo que TODA subida cae a la vía simple:
/// - sonda que LANZA → `pausadaPorQos` (no reintentable),
///   AppLog `sonda_qos_fallo` presente y ni un solo PUT al
///   bucket (la pausa corta antes de intentar);
/// - sonda que devuelve true → `pausadaPorQos` (la pausa
///   ordinaria de la vía simple no se rompe);
/// - sonda que devuelve false → la subida simple sigue su
///   curso y sube (control: la guarda no estorba).
///
/// Sin red real: el HttpOverrides reescribe SOLO el host
/// de Supabase a 127.0.0.1 (patrón de sync_tus_pausa_test).
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Peticiones POST al endpoint de objetos (la vía simple).
int _postsObjeto = 0;

Future<HttpServer> _servidorFalso() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      // Drena el cuerpo para no colgar al cliente.
      await req.fold(<int>[], (List<int> a, List<int> b) => a..addAll(b));
      if (req.method == 'POST' &&
          path == '/storage/v1/upload/resumable') {
        // TUS no disponible: _tusCrear devuelve null y la
        // subida cae a la vía simple.
        res.statusCode = 500;
      } else if (req.method == 'POST' &&
          path.startsWith('/storage/v1/object/')) {
        _postsObjeto++;
        res.statusCode = 200;
      } else {
        res.statusCode = 404;
      }
    } finally {
      await res.close();
    }
  });
  return server;
}

/// Reescribe SOLO el host de Supabase al servidor falso local.
class _Redirigir extends HttpOverrides {
  final int puerto;
  final String hostReal;
  _Redirigir(this.puerto, this.hostReal);
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    HttpOverrides.global = null;
    try {
      return _Cliente(HttpClient(context: context), puerto, hostReal);
    } finally {
      HttpOverrides.global = this;
    }
  }
}

class _Cliente implements HttpClient {
  final HttpClient _interno;
  final int _puerto;
  final String _hostReal;
  _Cliente(this._interno, this._puerto, this._hostReal);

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
          Future<bool> Function(Uri url, String scheme, String? realm)? f) =>
      _interno.authenticate = f;
  @override
  set authenticateProxy(
          Future<bool> Function(String host, int port, String scheme,
                  String? realm)?
              f) =>
      _interno.authenticateProxy = f;
  @override
  set badCertificateCallback(
          bool Function(X509Certificate cert, String host, int port)? f) =>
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

/// Espera activa a que el AppLog deje en disco el evento
/// (el flush es asíncrono por lotes, como en
/// bitacora_121_test).
Future<bool> _esperarEventoSonda() async {
  final db = await LocalDb.instance.db;
  for (var i = 0; i < 80; i++) {
    final filas = await db.query('app_log',
        where: 'evento = ?', whereArgs: ['sonda_qos_fallo']);
    if (filas.isNotEmpty) return true;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = 'test_yunque137_a02.db';
    server = await _servidorFalso();
    HttpOverrides.global =
        _Redirigir(server.port, Uri.parse(AppConfig.supabaseUrl).host);
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: 'dummy',
    );
  });

  tearDownAll(() async {
    await server.close(force: true);
    HttpOverrides.global = null;
  });

  setUp(() async {
    final dir = await getDatabasesPath();
    for (final suf in ['', '-wal', '-shm']) {
      try {
        await File(p.join(dir, 'test_yunque137_a02.db$suf')).delete();
      } catch (_) {}
    }
    await LocalDb.resetParaTest();
    final db = await LocalDb.instance.db;
    await db.delete('meta');
    await db.delete('app_log');
    _postsObjeto = 0;
  });

  Future<ResultadoSubidaFoto> subir(
          Future<bool> Function() sonda, String opUuid) =>
      SyncEngine.instance.subirFotoCola(
        opUuid: opUuid,
        tipo: 'display',
        objectPath: 'clientes/9/${opUuid}_display.jpg',
        bytes: Uint8List.fromList(List<int>.filled(64, 7)),
        claveTusLoc: 'tus_loc_${opUuid}_display',
        claveTusOffset: 'tus_offset_${opUuid}_display',
        debePausarPorCobro: sonda,
      );

  test('sonda que lanza en la vía simple: pausa QoS con '
      'AppLog, no reintentable que quema intentos', () async {
    final r = await subir(
        () async => throw StateError('lectura de pendientes rota'),
        'a02-lanza');
    expect(r.estado, EstadoSubida.pausadaPorQos,
        reason: 'un fallo de la SONDA no es un fallo de la '
            'foto: pausa fail-closed, como en la vía TUS');
    expect(_postsObjeto, 0,
        reason: 'la pausa corta antes de cualquier PUT');
    expect(await _esperarEventoSonda(), isTrue,
        reason: 'el fallo de la sonda deja el mismo rastro '
            'que en la vía TUS: AppLog sonda_qos_fallo');
  });

  test('sonda que pide pausa en la vía simple: pausadaPorQos '
      'sin PUT (la pausa ordinaria no se rompe)', () async {
    final r = await subir(() async => true, 'a02-pausa');
    expect(r.estado, EstadoSubida.pausadaPorQos);
    expect(_postsObjeto, 0);
  });

  test('sonda en calma: la vía simple sube como siempre '
      '(control)', () async {
    final r = await subir(() async => false, 'a02-sube');
    expect(r.estado, EstadoSubida.subida);
    expect(_postsObjeto, 1,
        reason: 'un solo POST al bucket por la vía simple');
  });
}
