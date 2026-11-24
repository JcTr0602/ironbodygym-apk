/// Argón M4A-10 (adjudicado, CONFIRMADO 3/3) — tres
/// defectos de la subida de fotos:
///
/// D1: el catch genérico por foto de subirFotosIncidencias
/// tragaba la SessionExpired que _subirFotoSimple relanza
/// a propósito (136-07): la foto se marcaba retry/error y
/// el bucle seguía contra la sesión muerta; el handler
/// `on SessionExpired` de la guarda era código muerto.
/// Con la corrección, subirFotosIncidencias RELANZA
/// SessionExpired y la fila queda en 'uploading' (el
/// estado del claim), no marcada por el catch.
///
/// D2: el claim suma intentos+1 ANTES de subir y la pausa
/// QoS no lo revertía: 4 pausas + 1 fallo real =
/// 'error' definitivo sin 5 subidas fallidas. Con la
/// corrección, la pausa devuelve la fila a 'retry' con el
/// contador que traía antes del claim. Escenario: la foto
/// entra con intentos=4; el primer PUT responde 500 y, al
/// mismo tiempo, entra un cobro a la cola (el servidor
/// falso lo siembra en la BD local); la guarda del
/// segundo intento pausa. La fila debe quedar en 'retry'
/// con intentos=4 (sin corregir: 5).
///
/// D3: _subirFotoTusCola creaba/medía la sesión TUS
/// (_tusCrear/_tusOffset) ANTES del primer chequeo QoS.
/// Con la corrección, si la sonda manda pausar, NO sale
/// ni una petición de red. Sin corregir, el POST a
/// /storage/v1/upload/resumable sale igual.
///
/// Servidor falso real (patrón de hbanco01_h03_drenado).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

/// Peticiones vistas por el servidor falso ('METODO path').
final List<String> peticiones = [];

/// Modo del POST a /storage/v1/object/...:
/// '401' = siempre 401 (sesión muerta); '500-inserta' =
/// primer POST 500 y siembra un cobro en la cola local;
/// cualquier otro valor = 200.
String modoStorageObjeto = '401';
bool _yaInsertoCobro = false;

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
    peticiones.add('${req.method} $path');
    final res = req.response;
    try {
      res.headers.contentType = ContentType.json;
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        final cuerpo = await utf8.decoder.bind(req).join();
        var email = 'pruebabanco@ironbody.gym';
        try {
          final e = (jsonDecode(cuerpo) as Map)['email'] as String?;
          if (e != null && e.isNotEmpty) email = e;
        } catch (_) {}
        res.write(jsonEncode(_respuestaAuth(email)));
      } else if (req.method == 'POST' &&
          path.contains('/storage/v1/object/')) {
        await req.drain<void>();
        if (modoStorageObjeto == '401') {
          res.statusCode = 401;
          res.write('{"message":"no autorizado"}');
        } else if (modoStorageObjeto == '500-inserta') {
          if (!_yaInsertoCobro) {
            _yaInsertoCobro = true;
            // Entra un cobro MIENTRAS la foto sube: la
            // guarda QoS del segundo intento debe pausar.
            final db = await LocalDb.instance.db;
            await db.insert('ops_queue', {
              'op_uuid': 'op-cobro-m4a10',
              'tipo': 'crear_cliente',
              'payload': jsonEncode({'nombre': 'Cobro M4A10'}),
              'estado': 'pendiente',
              'creada_ts': '2026-11-21T10:00:00-04:00',
            });
          }
          res.statusCode = 500;
          res.write('{"message":"fallo del storage"}');
        } else {
          res.write('{"Id":"ok"}');
        }
      } else if (req.method == 'POST') {
        res.statusCode = 201;
        res.write('[]');
      } else if (req.method == 'GET') {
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
  Future<HttpClientRequest> headUrl(Uri url) =>
      _interno.headUrl(_u(url));
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      _interno.patch(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _interno.patchUrl(_u(url));
}

/// JPEG mínimo válido (1x1) para la foto de la incidencia.
final Uint8List _jpegMinimo = base64Decode(
    '/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////2wBDAf//////////////////////////////////////////////////////////////////////////////////////wAARCAABAAEDASIAAhEBAxEB/8QAFAABAAAAAAAAAAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8AvwEf/9k=');

Future<File> _archivoFoto() async {
  final f = File(
      '${Directory.systemTemp.path}/m4a10_foto_test.jpg');
  await f.writeAsBytes(_jpegMinimo, flush: true);
  return f;
}

Future<void> _sembrarFoto(
  Database db, {
  required String fid,
  required int intentos,
  required String localPath,
}) async {
  await db.insert('incidencias_local', {
    'id': 'inc-m4a10',
    'tipo_id': '1',
    'descripcion': 'Foto M4A-10',
    'estado': 'pendiente',
    'version': 1,
    'sync_estado': 'synced',
    'creada_en': '2026-11-21T09:00:00-04:00',
    'actualizado_en': '2026-11-21T09:00:00-04:00',
  }, conflictAlgorithm: ConflictAlgorithm.ignore);
  await db.insert('incidencias_fotos', {
    'id': fid,
    'incidencia_id': 'inc-m4a10',
    'local_path': localPath,
    'tipo': 'evidencia',
    'sync_estado': 'pending',
    'intentos': intentos,
    'creado_en': '2026-11-21T09:00:00-04:00',
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_m4a10.db';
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
    peticiones.clear();
    _yaInsertoCobro = false;
    modoStorageObjeto = '401';
    final db = await LocalDb.instance.db;
    await db.delete('incidencias_fotos');
    await db.delete('incidencias_local');
    await db.delete('ops_queue');
  });

  test('M4A-10 D1: la SessionExpired de la subida se '
      'relanza; el catch no marca la foto', () async {
    final foto = await _archivoFoto();
    final db = await LocalDb.instance.db;
    await _sembrarFoto(db,
        fid: 'foto-m4a10-d1', intentos: 0, localPath: foto.path);
    modoStorageObjeto = '401';

    await expectLater(
      SyncEngine.instance.subirFotosIncidencias(),
      throwsA(isA<SessionExpired>()),
      reason: 'la sesión muerta debe llegar a la guarda '
          '(su handler deja de ser código muerto)',
    );

    final filas = await db.query('incidencias_fotos',
        where: 'id = ?', whereArgs: ['foto-m4a10-d1']);
    expect(filas.single['sync_estado'], 'uploading',
        reason: 'sin el rethrow, el catch genérico la '
            'habría marcado retry contra la sesión muerta');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('M4A-10 D2: la pausa QoS a mitad de subida no '
      'consume el cupo de intentos', () async {
    final foto = await _archivoFoto();
    final db = await LocalDb.instance.db;
    await _sembrarFoto(db,
        fid: 'foto-m4a10-d2', intentos: 4, localPath: foto.path);
    modoStorageObjeto = '500-inserta';

    await SyncEngine.instance.subirFotosIncidencias();

    final filas = await db.query('incidencias_fotos',
        where: 'id = ?', whereArgs: ['foto-m4a10-d2']);
    expect(filas.single['sync_estado'], 'retry');
    expect(filas.single['intentos'], 4,
        reason: 'la pausa revierte el +1 del claim: con '
            'intentos=5, el próximo fallo real la '
            'condenaría a error sin 5 subidas fallidas');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('M4A-10 D3: con la QoS mandando pausar, la vía TUS '
      'no crea ni mide sesión (cero red)', () async {
    peticiones.clear();

    final res = await SyncEngine.instance.subirFotoCola(
      opUuid: 'op-m4a10-d3',
      tipo: 'supl',
      objectPath: 'suplementos/foto-m4a10-d3.jpg',
      bytes: Uint8List.fromList(List.filled(2048, 7)),
      claveTusLoc: 'tus_loc_m4a10_d3',
      claveTusOffset: 'tus_offset_m4a10_d3',
      debePausarPorCobro: () async => true,
    );

    expect(res.estado, EstadoSubida.pausadaPorQos);
    expect(
      peticiones.where((p) => p.contains('/storage/')),
      isEmpty,
      reason: 'ni _tusCrear ni _tusOffset deben salir '
          'cuando la QoS ya manda pausar',
    );
  }, timeout: const Timeout(Duration(seconds: 120)));
}
