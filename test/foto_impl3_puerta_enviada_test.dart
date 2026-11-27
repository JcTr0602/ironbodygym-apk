/// FOTO-IMPL-3 (adjudicación del frente Fotos, §1(d)):
/// confirmación desacoplada de las esperas.
///
/// - Con una op en 'enviada' (el servidor YA la recibió) la
///   cola de fotos AVANZA: la puerta ya no la cuenta.
/// - Con una op en 'pendiente' la cola NO avanza (la Regla de
///   Hierro sigue intacta para el trabajo que sí compite).
/// - Si una op entra en 'pendiente' A MITAD de una subida, la
///   sonda por chunk pausa la foto en el chunk siguiente
///   (solape máximo: 1 chunk).
///
/// Servidor falso real (patrón de argon_m4a_10 /
/// foto_impl2_chunk_tus_test): la display de los dos primeros
/// tests lleva storage_path persistido (bytes ya en Storage;
/// _subirUna vincula sin red) y el tercer test sube por TUS
/// con la sonda cableada al conteo real de la puerta.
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

int _offsetServidor = 0;
bool _insertarPendienteEnPrimerPatch = false;
bool _yaInserto = false;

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
        res.headers.set('location',
            'http://127.0.0.1:${server.port}/upload/foto-impl3');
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
        if (_insertarPendienteEnPrimerPatch && !_yaInserto) {
          _yaInserto = true;
          // Una op NUEVA entra en 'pendiente' a mitad de la
          // subida (p. ej. la degradación de una 'enviada' que
          // el servidor no conocía): la sonda del siguiente
          // chunk debe pausar la foto.
          final db = await LocalDb.instance.db;
          await db.insert('ops_queue', {
            'op_uuid': 'op-impl3-tardia',
            'tipo': 'crear_cliente',
            'payload': jsonEncode({'nombre': 'Tardía'}),
            'estado': 'pendiente',
            'creada_ts': isoHabana(ahoraHabana()),
          });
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
        // HEAD de _hayRed y GETs: cualquier código > 0 vale.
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

Future<void> _sembrarDisplayConStoragePath(
    Database db, Directory dir, String opUuid, int clienteId) async {
  final archivo = File('${dir.path}/$opUuid-display.webp');
  await archivo.writeAsBytes(List.filled(1024, 3));
  await db.insert('fotos_cola', {
    'op_uuid': opUuid,
    'tipo': 'display',
    'cliente_id': clienteId,
    'ruta_local': archivo.path,
    'estado': 'pendiente',
    'intentos': 0,
    'creado_en': isoHabana(ahoraHabana()),
    'actualizado_en': isoHabana(ahoraHabana()),
    'storage_path': 'clientes/$clienteId/${opUuid}_display.webp',
  });
}

Future<void> _sembrarOp(
    Database db, String uuid, String estado) async {
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'crear_cliente',
    'payload': jsonEncode({'nombre': 'Op $uuid'}),
    'estado': estado,
    'creada_ts': isoHabana(ahoraHabana()),
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;
  late Directory docs;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    docs = await Directory.systemTemp.createTemp('foto_impl3_docs');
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
    _yaInserto = false;
    _insertarPendienteEnPrimerPatch = false;
  });

  test("con una op en 'enviada' la cola de fotos AVANZA",
      () async {
    final db = await _preparar();
    await db.insert('clientes', {
      'id': 901,
      'data': jsonEncode({'nombre': 'Cliente 901'}),
      'sync_seq': 1,
    });
    await _sembrarOp(db, 'op-impl3-enviada', 'enviada');
    await _sembrarDisplayConStoragePath(db, docs, 'op-impl3-a', 901);

    final n = await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));

    expect(n, 1,
        reason: "la 'enviada' ya está en el servidor: no frena "
            'la puerta de fotos');
    final filas = await db.query('fotos_cola',
        where: 'op_uuid = ?', whereArgs: ['op-impl3-a']);
    expect(filas.single['estado'], 'completada');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test("con una op en 'pendiente' la cola de fotos NO avanza",
      () async {
    final db = await _preparar();
    await db.insert('clientes', {
      'id': 902,
      'data': jsonEncode({'nombre': 'Cliente 902'}),
      'sync_seq': 1,
    });
    await _sembrarOp(db, 'op-impl3-pendiente', 'pendiente');
    await _sembrarDisplayConStoragePath(db, docs, 'op-impl3-b', 902);

    final n = await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));

    expect(n, 0,
        reason: "la 'pendiente' sí compite por la red: la "
            'Regla de Hierro la sigue frenando');
    final filas = await db.query('fotos_cola',
        where: 'op_uuid = ?', whereArgs: ['op-impl3-b']);
    expect(filas.single['estado'], 'pendiente');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test("una op que entra en 'pendiente' a mitad de subida pausa "
      'la foto en el siguiente chunk', () async {
    await _preparar();
    _insertarPendienteEnPrimerPatch = true;
    final bytes = Uint8List.fromList(List.filled(200 * 1024, 7));

    final res = await SyncEngine.instance.subirFotoCola(
      opUuid: 'op-impl3-c',
      tipo: 'display',
      objectPath: 'clientes/9/op-impl3-c_display.webp',
      bytes: bytes,
      claveTusLoc: 'tus_loc_impl3',
      claveTusOffset: 'tus_offset_impl3',
      // La sonda REAL de fotos_cola: el conteo de la puerta.
      debePausarPorCobro: () async =>
          await LocalDb.instance.countPendingOpsBloqueantesFoto() > 0,
    );

    expect(res.estado, EstadoSubida.pausadaPorQos,
        reason: 'la degradación a pendiente frena la subida');
    expect(_offsetServidor, 128 * 1024,
        reason: 'solo subió el primer chunk: el solape máximo '
            'es 1 chunk, no la subida entera');
    expect(_offsetServidor, lessThan(bytes.length));
  }, timeout: const Timeout(Duration(seconds: 120)));
}
