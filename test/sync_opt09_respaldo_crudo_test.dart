/// SYNC-OPT-09 REDUCIDA (1.51, PASADA_EMBER_151 L271-293):
/// el respaldo crudo de foto nace MARCADO y sube como pesada.
///
/// - Compresores que lanzan en ambos formatos + fuente de
///   3 MB → la variante nace con es_respaldo_crudo=1 y
///   tamano_bytes real.
/// - Regresión: display normal nace con bandera 0.
/// - Con la puerta QoS de pesada cerrada, el respaldo NO
///   sube; con la puerta abierta sube por TUS y vincula
///   (queda 'completada').
/// - Fila vieja sin marca (tamano_bytes NULL): el tamaño se
///   recalcula al leer/antes de subir, se persiste y la fila
///   entra por la misma puerta de pesada.
/// - Migración v80: la columna nace en onCreate y en
///   onUpgrade (paridad), y las filas viejas quedan en 0.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_image_compress_common/flutter_image_compress_common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/fotos_cola.dart';
import 'package:ironbody_gym/fotos_qos.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';
bool _compresorFalla = false;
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
            'location', 'http://127.0.0.1:${server.port}/upload/opt09');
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

const _tresMb = 3 * 1024 * 1024;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;
  late Directory docs;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    docs = await Directory.systemTemp.createTemp('opt09_docs');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => docs.path);
    FlutterImageCompressPlatform.instance = FlutterImageCompressCommon();
    FlutterImageCompress.validator.ignoreCheckSupportPlatform = true;
    messenger.setMockMethodCallHandler(
        const MethodChannel('flutter_image_compress'), (call) async {
      if (call.method != 'compressWithFileAndGetFile') return null;
      if (_compresorFalla) {
        throw PlatformException(
            code: 'compresor_roto', message: 'fallo simulado');
      }
      final args = call.arguments as List;
      final fuente = args[0] as String;
      final destino = args[4] as String;
      final f = File(destino);
      await f.parent.create(recursive: true);
      await f.writeAsBytes(await File(fuente).readAsBytes());
      return destino;
    });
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
    _compresorFalla = false;
    _offsetServidor = 0;
  });

  test('fotoEsPesada: bandera o tamaño sobre el umbral', () {
    expect(fotoEsPesada(esRespaldoCrudo: 1, tamanoBytes: 100), isTrue);
    expect(fotoEsPesada(esRespaldoCrudo: 0, tamanoBytes: _tresMb), isTrue);
    expect(fotoEsPesada(esRespaldoCrudo: 0, tamanoBytes: 100 * 1024),
        isFalse);
    expect(fotoEsPesada(esRespaldoCrudo: 0, tamanoBytes: null), isFalse);
  });

  test('compresores que lanzan + fuente de 3 MB → nace marcada '
      '(bandera 1, tamaño real)', () async {
    final db = await _preparar();
    await db.insert('clientes', {
      'id': 1302,
      'data': jsonEncode({'nombre': 'Crudo'}),
      'sync_seq': 1,
    });
    _compresorFalla = true;
    final origen = File('${docs.path}/fuente3mb.jpg');
    await origen.writeAsBytes(List.filled(_tresMb, 5));
    final n = await FotosColaService.instance.encolarFoto(
        opUuid: 'op-opt09-cruda', clienteId: 1302,
        rutaOriginal: origen.path);
    expect(n, 1);
    final filas = await db.query('fotos_cola',
        where: 'op_uuid = ?', whereArgs: ['op-opt09-cruda']);
    expect(filas, hasLength(1));
    expect(filas.single['tipo'], 'display');
    expect(filas.single['es_respaldo_crudo'], 1,
        reason: 'ambos compresores fallaron: la copia cruda '
            'nace marcada');
    expect(filas.single['tamano_bytes'], _tresMb,
        reason: 'el tamaño persistido es el real de la copia');
  }, timeout: const Timeout(Duration(seconds: 180)));

  test('regresión: display normal nace con bandera 0', () async {
    final db = await _preparar();
    await db.insert('clientes', {
      'id': 1303,
      'data': jsonEncode({'nombre': 'Normal'}),
      'sync_seq': 1,
    });
    final origen = File('${docs.path}/fuente_ok.jpg');
    await origen.writeAsBytes(List.filled(64 * 1024, 6));
    final n = await FotosColaService.instance.encolarFoto(
        opUuid: 'op-opt09-normal', clienteId: 1303,
        rutaOriginal: origen.path);
    expect(n, 1);
    final filas = await db.query('fotos_cola',
        where: 'op_uuid = ?', whereArgs: ['op-opt09-normal']);
    expect(filas.single['es_respaldo_crudo'], 0);
    expect(filas.single['tamano_bytes'], 64 * 1024);
  }, timeout: const Timeout(Duration(seconds: 180)));

  Future<Database> sembrarPesada(int clienteId, String opUuid,
      {int? tamano = _tresMb, int bandera = 1, int bytesArchivo = 1024}) async {
    final db = await _preparar();
    await db.insert('clientes', {
      'id': clienteId,
      'data': jsonEncode({'nombre': 'Cliente $clienteId'}),
      'sync_seq': 1,
    });
    final archivo = File('${docs.path}/$opUuid-display.jpg');
    await archivo.writeAsBytes(List.filled(bytesArchivo, 7));
    final sello = isoHabana(ahoraHabana());
    await db.insert('fotos_cola', {
      'op_uuid': opUuid,
      'tipo': 'display',
      'cliente_id': clienteId,
      'ruta_local': archivo.path,
      'tamano_bytes': tamano,
      'es_respaldo_crudo': bandera,
      'estado': 'pendiente',
      'intentos': 0,
      'creado_en': sello,
      'actualizado_en': sello,
    });
    return db;
  }

  test('puerta de pesada cerrada: el respaldo marcado NO sube',
      () async {
    final db = await sembrarPesada(1304, 'op-opt09-p1');
    final n = await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 120));
    expect(n, 0,
        reason: 'sin holgura QoS, la pesada espera como la '
            "'original' grande");
    final filas = await db.query('fotos_cola',
        where: 'op_uuid = ?', whereArgs: ['op-opt09-p1']);
    expect(filas.single['estado'], 'pendiente');
  }, timeout: const Timeout(Duration(seconds: 240)));

  test('puerta de pesada abierta: el respaldo sube y vincula',
      () async {
    final db = await sembrarPesada(1305, 'op-opt09-p2');
    // Holgura de sobra: ops vacía desde hace 20 min (instante
    // real en meta, como lo persiste el propio servicio).
    await LocalDb.instance.setMeta(
        'qos_ops_vacia_desde',
        DateTime.now()
            .toUtc()
            .subtract(const Duration(minutes: 20))
            .toIso8601String());
    final n = await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 120));
    expect(n, 1);
    final filas = await db.query('fotos_cola',
        where: 'op_uuid = ?', whereArgs: ['op-opt09-p2']);
    expect(filas.single['estado'], 'completada');
    expect(_offsetServidor, 1024,
        reason: 'los bytes subieron por el camino TUS de '
            'chunks (el de la variante pesada/original)');
  }, timeout: const Timeout(Duration(seconds: 240)));

  test('fila vieja sin marca (tamano NULL): recalcula el '
      'tamaño, lo persiste y entra por la puerta de pesada',
      () async {
    final db = await sembrarPesada(1306, 'op-opt09-vieja',
        tamano: null, bandera: 0, bytesArchivo: _tresMb);
    final n = await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 120));
    expect(n, 0,
        reason: 'con el tamaño recalculado (3 MB) la fila es '
            'pesada: la puerta cerrada la retiene');
    final filas = await db.query('fotos_cola',
        where: 'op_uuid = ?', whereArgs: ['op-opt09-vieja']);
    expect(filas.single['estado'], 'pendiente');
    expect(filas.single['tamano_bytes'], _tresMb,
        reason: 'el tamaño recalculado quedó persistido');
  }, timeout: const Timeout(Duration(seconds: 240)));

  test('migración v80: es_respaldo_crudo nace en onCreate y '
      'llega por onUpgrade conservando las filas', () async {
    // onCreate (instalación limpia de esta corrida).
    final dbNueva = await _preparar();
    final colsNueva = await dbNueva.rawQuery(
        "PRAGMA table_info('fotos_cola')");
    expect(colsNueva.map((c) => c['name']),
        contains('es_respaldo_crudo'));
    expect(LocalDb.versionActual, 80);

    // onUpgrade: BD «vieja» en v79 con la DDL sin la columna
    // y una fila viva; al abrirla con LocalDb (v80) la
    // columna aparece y la fila queda con 0.
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    await LocalDb.resetParaTest();
    for (final sufijo in ['', '-wal', '-shm']) {
      try {
        await File('$dbPath$sufijo').delete();
      } catch (_) {}
    }
    final vieja = await databaseFactoryFfi.openDatabase(dbPath,
        options: OpenDatabaseOptions(
          version: 79,
          onCreate: (d, v) async {
            await d.execute('CREATE TABLE fotos_cola ('
                'id INTEGER PRIMARY KEY AUTOINCREMENT, '
                'op_uuid TEXT NOT NULL, '
                "tipo TEXT NOT NULL CHECK(tipo IN ('thumb', 'display', 'original')), "
                'cliente_id INTEGER, suplemento_id INTEGER, '
                'ruta_local TEXT NOT NULL, storage_path TEXT, '
                'tamano_bytes INTEGER, '
                "estado TEXT NOT NULL DEFAULT 'pendiente', "
                'intentos INTEGER NOT NULL DEFAULT 0, '
                'ultimo_error TEXT, worker_id TEXT, '
                'lease_hasta TEXT, proximo_intento_en TEXT, '
                'forzar_qos INTEGER NOT NULL DEFAULT 0, '
                'telegram_id INTEGER, '
                'creado_en TEXT NOT NULL, '
                'actualizado_en TEXT NOT NULL)');
            await d.insert('fotos_cola', {
              'op_uuid': 'op-opt09-legada',
              'tipo': 'display',
              'ruta_local': '/tmp/legada.jpg',
              'estado': 'pendiente',
              'creado_en': '2026-12-01T00:00:00.000',
              'actualizado_en': '2026-12-01T00:00:00.000',
            });
          },
        ));
    await vieja.close();
    await LocalDb.resetParaTest();
    final dbMigrada = await LocalDb.instance.db;
    final colsMigrada = await dbMigrada.rawQuery(
        "PRAGMA table_info('fotos_cola')");
    expect(colsMigrada.map((c) => c['name']),
        contains('es_respaldo_crudo'),
        reason: 'paridad onCreate/onUpgrade para la columna');
    final filas = await dbMigrada.query('fotos_cola',
        where: 'op_uuid = ?', whereArgs: ['op-opt09-legada']);
    expect(filas, hasLength(1));
    expect(filas.single['es_respaldo_crudo'], 0,
        reason: 'la fila vieja nace sin marca: su pesadez se '
            'deriva del tamaño recalculado');
  }, timeout: const Timeout(Duration(seconds: 240)));
}
