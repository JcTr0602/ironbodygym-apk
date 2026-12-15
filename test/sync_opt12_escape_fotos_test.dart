/// SYNC-OPT-12 (1.51, PASADA_EMBER_151 L365-403): escape de
/// fotos frente a bloqueantes viejas.
///
/// - (1) 'pendiente' de 8 días + foto de 8 días → sube.
/// - (2) 'pendiente' de 1 h + foto de 8 días → no sube.
/// - (3) muerta de 30 días + fresca de 1 h + foto de 8 días
///   → no sube (la exención es POR OP, no por «la más vieja»).
/// - (4) cobro retenido por Deshacer vigente + foto de 8 días
///   → no sube (veto absoluto de la retención).
/// - (5) todas las bloqueantes viejas + foto de 1 día → no
///   sale por esta vía.
/// - (6) con el escape concedido, la sonda por chunk no
///   re-para la foto por la misma op vieja (subida TUS real
///   de punta a punta contra el servidor falso).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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

int _offsetServidor = 0;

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
        res.statusCode = 201;
        res.headers.set(
            'location', 'http://127.0.0.1:${server.port}/upload/opt12');
        await res.close();
      } else if (req.method == 'HEAD' && path.startsWith('/upload/')) {
        res.statusCode = 200;
        res.headers.set('upload-offset', '$_offsetServidor');
        await res.close();
      } else if (req.method == 'PATCH' && path.startsWith('/upload/')) {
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

Future<Database> _preparar() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  await LocalDb.resetParaTest();
  for (final sufijo in ['', '-wal', '-shm']) {
    try {
      await File('$dbPath$sufijo').delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  return LocalDb.instance.db;
}

String _isoHace(Duration d) => isoHabana(ahoraHabana().subtract(d));

Future<void> _sembrarOpBloqueante(Database db, String uuid,
    {required Duration edad, String estado = 'pendiente',
    DateTime? retenerHasta}) async {
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'pago_mensual',
    'payload': jsonEncode({'monto': 4000}),
    'estado': estado,
    'creada_ts': _isoHace(edad),
    if (retenerHasta != null)
      'proximo_reintento': isoHabana(retenerHasta),
  });
}

Future<void> _sembrarFoto(Database db, Directory dir, String opUuid,
    int clienteId,
    {required Duration edad, bool conStoragePath = true,
    int bytes = 1024}) async {
  final archivo = File('${dir.path}/$opUuid-display.webp');
  await archivo.writeAsBytes(List.filled(bytes, 3));
  final sello = _isoHace(edad);
  await db.insert('fotos_cola', {
    'op_uuid': opUuid,
    'tipo': 'display',
    'cliente_id': clienteId,
    'ruta_local': archivo.path,
    'estado': 'pendiente',
    'intentos': 0,
    'creado_en': sello,
    'actualizado_en': sello,
    if (conStoragePath)
      'storage_path': 'clientes/$clienteId/${opUuid}_display.webp',
  });
}

Future<String> _estadoFoto(Database db, String opUuid) async {
  final filas = await db.query('fotos_cola',
      columns: ['estado'], where: 'op_uuid = ?', whereArgs: [opUuid]);
  return '${filas.single['estado']}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;
  late Directory docs;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    docs = await Directory.systemTemp.createTemp('opt12_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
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
  });

  setUp(() {
    _offsetServidor = 0;
  });

  Future<Database> prepararConCliente(int id) async {
    final db = await _preparar();
    await db.insert('clientes', {
      'id': id,
      'data': jsonEncode({'nombre': 'Cliente $id'}),
      'sync_seq': 1,
    });
    return db;
  }

  test('(1) pendiente de 8 días + foto de 8 días → sube', () async {
    final db = await prepararConCliente(1201);
    await _sembrarOpBloqueante(db, 'op-opt12-b1',
        edad: const Duration(days: 8));
    await _sembrarFoto(db, docs, 'op-opt12-f1', 1201,
        edad: const Duration(days: 8));
    final n = await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    expect(n, 1);
    expect(await _estadoFoto(db, 'op-opt12-f1'), 'completada');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('(2) pendiente de 1 h + foto de 8 días → no sube', () async {
    final db = await prepararConCliente(1202);
    await _sembrarOpBloqueante(db, 'op-opt12-b2',
        edad: const Duration(hours: 1));
    await _sembrarFoto(db, docs, 'op-opt12-f2', 1202,
        edad: const Duration(days: 8));
    final n = await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    expect(n, 0);
    expect(await _estadoFoto(db, 'op-opt12-f2'), 'pendiente');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('(3) muerta de 30 días + fresca de 1 h + foto de 8 días '
      '→ no sube', () async {
    final db = await prepararConCliente(1203);
    await _sembrarOpBloqueante(db, 'op-opt12-b3a',
        edad: const Duration(days: 30));
    await _sembrarOpBloqueante(db, 'op-opt12-b3b',
        edad: const Duration(hours: 1));
    await _sembrarFoto(db, docs, 'op-opt12-f3', 1203,
        edad: const Duration(days: 8));
    final n = await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    expect(n, 0);
    expect(await _estadoFoto(db, 'op-opt12-f3'), 'pendiente');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('(4) cobro retenido por Deshacer vigente + foto de 8 días '
      '→ no sube', () async {
    final db = await prepararConCliente(1204);
    await _sembrarOpBloqueante(db, 'op-opt12-b4',
        edad: const Duration(days: 8),
        retenerHasta: ahoraHabana().add(const Duration(minutes: 10)));
    await _sembrarFoto(db, docs, 'op-opt12-f4', 1204,
        edad: const Duration(days: 8));
    final n = await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    expect(n, 0);
    expect(await _estadoFoto(db, 'op-opt12-f4'), 'pendiente');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('(5) bloqueantes viejas + foto de 1 día → no sale por '
      'esta vía', () async {
    final db = await prepararConCliente(1205);
    await _sembrarOpBloqueante(db, 'op-opt12-b5',
        edad: const Duration(days: 8));
    await _sembrarFoto(db, docs, 'op-opt12-f5', 1205,
        edad: const Duration(days: 1));
    final n = await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    expect(n, 0);
    expect(await _estadoFoto(db, 'op-opt12-f5'), 'pendiente');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('(6) escape concedido: la sonda por chunk no re-para la '
      'foto por la misma op vieja (TUS completo)', () async {
    final db = await prepararConCliente(1206);
    await _sembrarOpBloqueante(db, 'op-opt12-b6',
        edad: const Duration(days: 8));
    const total = 200 * 1024;
    await _sembrarFoto(db, docs, 'op-opt12-f6', 1206,
        edad: const Duration(days: 8),
        conStoragePath: false, bytes: total);
    final n = await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 240));
    expect(n, 1);
    expect(await _estadoFoto(db, 'op-opt12-f6'), 'completada');
    expect(_offsetServidor, total,
        reason: 'la subida TUS llegó entera: ningún chunk '
            'pausó por la op vieja eximida');
  }, timeout: const Timeout(Duration(seconds: 300)));

  test('sonda: una bloqueante NUEVA sí pausa aunque haya '
      'snapshot de escape', () async {
    final db = await _preparar();
    await _sembrarOpBloqueante(db, 'op-opt12-b7',
        edad: const Duration(days: 8));
    final puerta =
        await LocalDb.instance.estadoPuertaBloqueantesFoto();
    expect(puerta.escapeParcial, isTrue);
    expect(puerta.eximidas, contains('op-opt12-b7'));
    expect(
        await LocalDb.instance
            .debePausarFotoPorBloqueantes(eximidas: puerta.eximidas),
        isFalse,
        reason: 'la misma op vieja eximida no pausa');
    await _sembrarOpBloqueante(db, 'op-opt12-b7nueva',
        edad: const Duration(minutes: 1));
    expect(
        await LocalDb.instance
            .debePausarFotoPorBloqueantes(eximidas: puerta.eximidas),
        isTrue,
        reason: 'una bloqueante nueva sí pausa');
    // Y una retención NUEVA sobre la op eximida también pausa.
    final db2 = await _preparar();
    await _sembrarOpBloqueante(db2, 'op-opt12-b8',
        edad: const Duration(days: 8));
    final puerta2 =
        await LocalDb.instance.estadoPuertaBloqueantesFoto();
    await db2.update(
        'ops_queue',
        {
          'proximo_reintento':
              isoHabana(ahoraHabana().add(const Duration(minutes: 5)))
        },
        where: 'op_uuid = ?', whereArgs: ['op-opt12-b8']);
    expect(
        await LocalDb.instance
            .debePausarFotoPorBloqueantes(eximidas: puerta2.eximidas),
        isTrue,
        reason: 'retención nueva sobre la eximida: pausa');
  }, timeout: const Timeout(Duration(seconds: 120)));
}
