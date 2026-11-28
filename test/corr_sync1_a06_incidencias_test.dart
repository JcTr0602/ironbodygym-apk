/// SYNC-1 A-06 (auditoría Neon 4, CONFIRMADA): los pulls de
/// incidencias paginaban sin guarda de lock vivo ni corte,
/// la bandera de re-descarga se limpiaba también con
/// conflicto (contra su propio comentario) y el espejo no
/// purgaba jamás las incidencias borradas en el servidor
/// (el pull solo hace upsert: el fantasma era eterno).
///
/// Conductual contra el doble, vía pull():
///  1. Pasada forzada completa limpia (bandera del
///     manifiesto puesta, el servidor enseña solo la fila 1):
///     el fantasma 99 desaparece del espejo, la 98 con
///     trabajo local 'pending' se protege, la 1 queda, y la
///     bandera se limpia.
///  2. Con conflicto de corrida (la fila 1 está 'pending'
///     en local): la bandera NO se limpia — la re-descarga
///     no se da por consumida.
///
/// Contrato de fuente: los 4 pulls vivos llevan la guarda
/// de lock y el corte por página, y los dos llamadores con
/// presupuesto (_doPull y _doPullConfirmacion) lo pasan.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _dbA06 = 'test_corr_sync1_a06.db';
const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

/// La fila de incidencia que el servidor «enseña» (id 1).
Map<String, dynamic> _filaServidor({int version = 1}) => {
      'id': 1,
      'tipo': 'sync',
      'entidad': 'cliente',
      'entidad_id': 7,
      'visibilidad': 'compartida',
      'tipo_id': null,
      'descripcion': 'Incidencia viva del servidor',
      'detalle': null,
      'estado': 'pendiente',
      'asignado_a': null,
      'prioridad': 'media',
      'fecha_limite': null,
      'ubicacion': null,
      'creada_por': 'dueno',
      'creada_en': '2026-11-20T10:00:00-05:00',
      'resuelta_por': null,
      'resuelta_en': null,
      'nota_resolucion': null,
      'version': version,
      'actualizada_en': '2026-11-20T10:00:00-05:00',
      'sync_seq': 10,
    };

class _ServidorFalso {
  HttpServer? _srv;

  int get puerto => _srv!.port;

  Future<void> arrancar() async {
    _srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _srv!.listen(_atender);
  }

  Future<void> cerrar() async => _srv?.close(force: true);

  void _responder(HttpRequest req, int status, Object? cuerpo) {
    req.response.statusCode = status;
    req.response.headers.contentType = ContentType.json;
    req.response.write(cuerpo is String ? cuerpo : jsonEncode(cuerpo));
    req.response.close();
  }

  String _jwt() {
    String b64(String s) =>
        base64Url.encode(utf8.encode(s)).replaceAll('=', '');
    final exp =
        (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
    return '${b64('{"alg":"HS256","typ":"JWT"}')}'
        '.${b64('{"exp":$exp,"sub":"uuid-dueno",'
            '"email":"jctr0602@ironbody.gym","aud":"authenticated",'
            '"app_metadata":{"telegram_id":0}}')}'
        '.firma';
  }

  Map<String, dynamic> _auth() => {
        'access_token': _jwt(),
        'token_type': 'bearer',
        'expires_in': 3600,
        'refresh_token': 'refresh-falso',
        'user': {
          'id': 'uuid-dueno',
          'email': 'jctr0602@ironbody.gym',
          'aud': 'authenticated',
          'app_metadata': {'telegram_id': 0},
          'user_metadata': <String, dynamic>{},
        },
      };

  Future<void> _atender(HttpRequest req) async {
    final path = req.uri.path;
    await utf8.decoder.bind(req).join();
    try {
      if (path == '/auth/v1/token') {
        return _responder(req, 200, _auth());
      }
      if (req.method == 'GET' && path == '/rest/v1/sync_estado') {
        return _responder(req, 200, [
          {
            'id': 1,
            'server_seq': 500,
            'ajustes': <String, dynamic>{},
            'usuarios': <dynamic>[],
            'actividad': <dynamic>[],
          }
        ]);
      }
      if (req.method == 'GET' &&
          path == '/rest/v1/sync_incidencias') {
        // Paginación por cursor: desde 0 enseña la fila 1;
        // por encima de su seq, nada.
        final gt = req.uri.queryParameters['sync_seq'] ?? '';
        final desde = int.tryParse(gt.replaceAll('gt.', '')) ?? 0;
        return _responder(
            req, 200, desde < 10 ? [_filaServidor()] : <dynamic>[]);
      }
      if (req.method == 'GET') return _responder(req, 200, '[]');
      if (req.method == 'POST') return _responder(req, 201, '[]');
      return _responder(req, 204, '');
    } catch (e) {
      return _responder(req, 500, {'error': '$e'});
    }
  }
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
  void addProxyCredentials(String host, int port, String realm,
          HttpClientCredentials c) =>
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

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, '$_dbA06$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<void> _sembrarEspejo(Database db, int id) async {
  await db.insert('incidencias_mirror', {
    'id': id,
    'tipo': 'sync',
    'entidad': 'cliente',
    'entidad_id': 7,
    'visibilidad': 'compartida',
    'descripcion': 'fila espejo $id',
    'estado': 'pendiente',
    'prioridad': 'media',
    'creada_por': 'dueno',
    'creada_en': '2026-11-20T10:00:00-05:00',
    'version': 1,
    'actualizada_en': '2026-11-20T10:00:00-05:00',
    'sync_seq': 5,
  });
}

Future<Set<int>> _idsEspejo(Database db) async {
  final rows = await db.query('incidencias_mirror', columns: ['id']);
  // La columna id del espejo es TEXT: normalizar a int.
  return rows.map((r) => int.parse('${r['id']}')).toSet();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final servidor = _ServidorFalso();
  final engine = SyncEngine.instance;

  group('A-06 · conductual contra el doble', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = _dbA06;
      await servidor.arrancar();
      HttpOverrides.global = _RedirigirSupabase(servidor.puerto);
      await Supabase.initialize(
          url: AppConfig.supabaseUrl,
          publishableKey: 'dummy',
          authOptions:
              const FlutterAuthClientOptions(autoRefreshToken: false));
      await Supabase.instance.client.auth.signInWithPassword(
        email: 'jctr0602@ironbody.gym',
        password: 'clave-falsa-de-test',
      );
      expect(AuthService().loggedIn, isTrue);
    });

    tearDownAll(() async {
      await servidor.cerrar();
      HttpOverrides.global = null;
      LocalDb.nombreArchivoDbForzado = null;
    });

    setUp(() async {
      engine.cancelarBarridosDiferidosParaTest();
      await _bdVacia();
    });

    tearDown(() {
      engine.cancelarBarridosDiferidosParaTest();
    });

    test('pasada forzada limpia: el fantasma se purga, el '
        'pendiente se protege y la bandera se limpia',
        () async {
      final db = await LocalDb.instance.db;
      await _sembrarEspejo(db, 1);
      await _sembrarEspejo(db, 99); // fantasma: no está en el servidor
      await _sembrarEspejo(db, 98); // fantasma pero con local pending
      await db.insert('incidencias_local', {
        'id': 98,
        'tipo': 'sync',
        'entidad': 'cliente',
        'entidad_id': 7,
        'visibilidad': 'compartida',
        'descripcion': 'local pendiente 98',
        'estado': 'pendiente',
        'prioridad': 'media',
        'creada_por': 'dueno',
        'creada_en': '2026-11-20T10:00:00-05:00',
        'version': 1,
        'sync_estado': 'pending',
      });
      await LocalDb.instance
          .setMeta('forzar_redescarga_incidencias_mirror', '1');

      final res = await engine.pull();
      expect(res.corrio, isTrue, reason: 'motivo=${res.motivoNoCorrio}');

      final ids = await _idsEspejo(db);
      expect(ids, contains(1), reason: 'la viva del servidor queda');
      expect(ids, isNot(contains(99)),
          reason: 'el fantasma (borrada en el servidor) sigue '
              'en el espejo: el pull solo hacía upsert');
      expect(ids, contains(98),
          reason: 'la fila con trabajo local pending NO es un '
              'fantasma: su op manda');
      expect(
          await LocalDb.instance
              .getMeta('forzar_redescarga_incidencias_mirror'),
          '',
          reason: 'pasada completa y limpia: la bandera se '
              'consume');
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('con conflicto de corrida la bandera NO se limpia',
        () async {
      final db = await LocalDb.instance.db;
      await _sembrarEspejo(db, 1);
      // La fila 1 tiene trabajo local sin subir: la pasada
      // la retiene (conflicto) y no puede darse por completa.
      await db.insert('incidencias_local', {
        'id': 1,
        'tipo': 'sync',
        'entidad': 'cliente',
        'entidad_id': 7,
        'visibilidad': 'compartida',
        'descripcion': 'local pendiente 1',
        'estado': 'pendiente',
        'prioridad': 'media',
        'creada_por': 'dueno',
        'creada_en': '2026-11-20T10:00:00-05:00',
        'version': 1,
        'sync_estado': 'pending',
      });
      await LocalDb.instance
          .setMeta('forzar_redescarga_incidencias_mirror', '1');

      final res = await engine.pull();
      expect(res.corrio, isTrue, reason: 'motivo=${res.motivoNoCorrio}');

      expect(
          await LocalDb.instance
              .getMeta('forzar_redescarga_incidencias_mirror'),
          '1',
          reason: 'con conflicto, la re-descarga no se dio '
              'por consumida: la bandera sobrevive al próximo '
              'ciclo (su comentario ya lo prometía)');
    }, timeout: const Timeout(Duration(seconds: 120)));
  });

  group('A-06 · contrato de fuente', () {
    final sync = File('lib/sync.dart').readAsStringSync();

    String cuerpoDe(String firma, String siguiente) {
      final i = sync.indexOf(firma);
      expect(i, isNonNegative, reason: 'no se encontró $firma');
      final j = sync.indexOf(siguiente, i + firma.length);
      expect(j, greaterThan(i), reason: 'no se encontró $siguiente');
      return sync.substring(i, j);
    }

    test('los 4 pulls vivos guardan lock y corte por página',
        () {
      final casos = <(String, String)>[
        (
          'Future<int> _pullTiposIncidencia(',
          'Future<int> _pullIncidencias('
        ),
        (
          'Future<int> _pullIncidencias(',
          'Future<int> _pullIncidenciasComentarios('
        ),
        (
          'Future<int> _pullIncidenciasComentarios(',
          'Future<int> _pullIncidenciasFotos('
        ),
        (
          'Future<int> _pullIncidenciasFotos(',
          'Future<void> _pullIncidenciasHistorial('
        ),
      ];
      for (final (firma, siguiente) in casos) {
        final cuerpo = cuerpoDe(firma, siguiente);
        expect(cuerpo, contains('{CorteManifiesto? corte}'),
            reason: '$firma no recibe el corte');
        final iLock = cuerpo.indexOf('_exigirLockVivo()');
        final iCorte = cuerpo.indexOf('corte.agotado');
        final iGet = cuerpo.indexOf('_getAuth(');
        expect(iLock, isNonNegative,
            reason: '$firma pagina sin guarda de lock vivo');
        expect(iCorte, isNonNegative,
            reason: '$firma pagina sin corte');
        expect(iLock, lessThan(iGet));
        expect(iCorte, lessThan(iGet));
      }
    });

    test('los llamadores con presupuesto pasan el corte', () {
      expect(
          sync,
          contains(
              'bajados += await _pullIncidencias(corte: corte);'));
      expect(sync,
          contains('await _pullIncidencias(corte: corte);'));
      expect(
          sync,
          contains(
              'await _pullIncidenciasFotos(corte: corte);'));
    });

    test('la purga y la condición de bandera viven en '
        '_pullIncidencias', () {
      final cuerpo = cuerpoDe('Future<int> _pullIncidencias(',
          'Future<int> _pullIncidenciasComentarios(');
      expect(
          cuerpo,
          contains('forzarCompletaIncidencias &&\n'
              '          finDeFlujo &&\n'
              '          !huboConflictoCorrida'));
      expect(cuerpo,
          contains('_purgarFantasmasIncidencias(vistosServidor)'));
      expect(sync, contains("sync_estado = 'pending'"),
          reason: 'la purga perdió su protección de filas '
              'con trabajo local pendiente');
    });
  });
}
