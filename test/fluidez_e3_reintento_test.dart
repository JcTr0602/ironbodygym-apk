/// 1.39 (Fluidez E-3, adjudicación Neon F-G2): el push en
/// segundo plano que rebota contra el candado ya no se pierde.
///
/// Contrato:
/// - LocalDb.hayOpsReclamablesAhora es el predicado EXACTO de
///   pendientesParaEnvio (sin forzar): una op en su ventana de
///   Deshacer o en backoff NO es reclamable; el conteo crudo
///   porSubir la contaría y encadenaría pushes en vano.
/// - Rebote intra-isolate: la bandera se coalesce (10 rebotes =
///   1 push encadenado a los 200 ms de soltar el candado).
/// - Rebote cross-isolate: un único temporizador de 20 s, tope
///   de 3 intentos, que al disparar exige reclamables reales;
///   sinSesion no arma nada.
/// - Camino real (doble en proceso): un pushEnSegundoPlano
///   lanzado MIENTRAS un pull tiene el candado sube la op al
///   soltarlo, como corrida 'solo_push' del diario.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/diario_sync.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _dbFluidez = 'test_fluidez_e3.db';
const _dbReal = 'test_fluidez_e3_real.db';
const _uuidRed = 'fl000000-0000-4000-8000-000000000021';

Future<void> _bdVacia(String nombre) async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, '$nombre$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<void> _insertarOp({
  required String uuid,
  String estado = 'pendiente',
  String? userId,
  String? proximoReintento,
}) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'confirmar_entrega',
    'payload': jsonEncode({'cliente_id': 7}),
    'estado': estado,
    'user_id': userId,
    'proximo_reintento': proximoReintento,
    'creada_ts': '2026-11-24T20:00:00-05:00',
  });
}

String _en(Duration d) => isoHabana(ahoraHabana().add(d));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('E-3 · predicado exacto hayOpsReclamablesAhora', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = _dbFluidez;
    });

    setUp(() async {
      await _bdVacia(_dbFluidez);
    });

    test('pendiente sin reintento: reclamable', () async {
      await _insertarOp(uuid: 'a1');
      expect(await LocalDb.instance.hayOpsReclamablesAhora('u1'),
          isTrue);
      expect(await LocalDb.instance.hayOpsReclamablesAhora(null),
          isTrue);
    });

    test('pendiente en ventana de Deshacer (reintento futuro): '
        'NO reclamable — la trampa del conteo crudo', () async {
      await _insertarOp(
          uuid: 'a2', proximoReintento: _en(const Duration(seconds: 15)));
      expect(await LocalDb.instance.hayOpsReclamablesAhora('u1'),
          isFalse,
          reason: 'porSubir la contaría; el predicado exacto no');
    });

    test('error en backoff (reintento futuro): NO reclamable; '
        'con el backoff vencido: reclamable', () async {
      await _insertarOp(
          uuid: 'a3',
          estado: 'error',
          proximoReintento: _en(const Duration(minutes: 10)));
      expect(await LocalDb.instance.hayOpsReclamablesAhora('u1'),
          isFalse);
      final db = await LocalDb.instance.db;
      await db.update('ops_queue',
          {'proximo_reintento': _en(const Duration(minutes: -1))},
          where: 'op_uuid = ?', whereArgs: ['a3']);
      expect(await LocalDb.instance.hayOpsReclamablesAhora('u1'),
          isTrue);
    });

    test('enviada o aplicada: NO reclamables por el push', () async {
      await _insertarOp(uuid: 'a4', estado: 'enviada');
      await _insertarOp(uuid: 'a5', estado: 'aplicada');
      expect(await LocalDb.instance.hayOpsReclamablesAhora('u1'),
          isFalse);
    });

    test('autor: la ajena no cuenta para mí; la sin autor sí',
        () async {
      await _insertarOp(uuid: 'a6', userId: 'otro');
      expect(await LocalDb.instance.hayOpsReclamablesAhora('u1'),
          isFalse);
      expect(await LocalDb.instance.hayOpsReclamablesAhora('otro'),
          isTrue);
      await _insertarOp(uuid: 'a7');
      expect(await LocalDb.instance.hayOpsReclamablesAhora('u1'),
          isTrue,
          reason: 'las ops sin autor suben con la sesión que haya');
    });

    test('mezcla: retenida + reclamable = reclamable', () async {
      await _insertarOp(
          uuid: 'a8', proximoReintento: _en(const Duration(hours: 1)));
      await _insertarOp(uuid: 'a9');
      expect(await LocalDb.instance.hayOpsReclamablesAhora('u1'),
          isTrue);
    });
  });

  group('E-3 · maquinaria de rebotes', () {
    setUp(() async {
      SyncEngine.instance.limpiarReintentosPushParaTest();
      SyncEngine.instance.corriendoParaTest = false;
      await _bdVacia(_dbFluidez);
    });

    tearDown(() {
      SyncEngine.instance.limpiarReintentosPushParaTest();
      SyncEngine.instance.corriendoParaTest = false;
    });

    test('10 rebotes intra-isolate se coalescen en UN push '
        'encadenado (reloj falso)', () {
      fakeAsync((async) {
        final e = SyncEngine.instance;
        e.corriendoParaTest = true;
        for (var i = 0; i < 10; i++) {
          e.registrarRebotePushParaTest(SyncMotivoNoCorrio.enCurso);
        }
        expect(e.pushPendienteTrasLockParaTest, isTrue);
        expect(async.pendingTimers, isEmpty,
            reason: 'la bandera no arma temporizadores: espera '
                'a que la corrida suelte el candado');
        // La corrida suelta (el finally real hace esto tras
        // liberarSyncLock):
        e.corriendoParaTest = false;
        expect(e.consumirPushPendienteTrasLockParaTest(), isTrue);
        expect(e.pushPendienteTrasLockParaTest, isFalse);
        expect(async.pendingTimers.length, 1,
            reason: 'diez rebotes = un solo re-disparo a 200 ms');
        expect(e.consumirPushPendienteTrasLockParaTest(), isFalse,
            reason: 'la bandera ya se consumió: no hay segundo');
        async.elapse(const Duration(milliseconds: 200));
        async.flushMicrotasks();
        // El push encadenado corrió y rebotó por sinSesion (no
        // hay sesión en este grupo): no arma nada más.
        expect(e.pushPendienteTrasLockParaTest, isFalse);
        expect(e.reintentoLockExternoArmadoParaTest, isFalse);
        expect(async.pendingTimers, isEmpty);
        e.limpiarReintentosPushParaTest();
      });
    });

    test('sinSesion no arma ni bandera ni temporizador', () {
      final e = SyncEngine.instance;
      e.registrarRebotePushParaTest(SyncMotivoNoCorrio.sinSesion);
      expect(e.pushPendienteTrasLockParaTest, isFalse);
      expect(e.reintentoLockExternoArmadoParaTest, isFalse);
    });

    test('cross-isolate: temporizador único y tope de 3 '
        'intentos', () async {
      final e = SyncEngine.instance;
      // Sin ops reclamables en la BD vacía: cada disparo cuenta
      // un intento y no re-arma por sí solo.
      for (var i = 1; i <= 3; i++) {
        e.registrarRebotePushParaTest(SyncMotivoNoCorrio.enCurso);
        expect(e.reintentoLockExternoArmadoParaTest, isTrue,
            reason: 'el intento $i se arma');
        e.registrarRebotePushParaTest(SyncMotivoNoCorrio.enCurso);
        expect(e.intentosReintentoLockExternoParaTest, i - 1,
            reason: 're-armar con el temporizador vivo no crea '
                'otro ni consume intentos');
        await e.dispararReintentoLockExternoParaTest();
        expect(e.intentosReintentoLockExternoParaTest, i);
        expect(e.reintentoLockExternoArmadoParaTest, isFalse);
      }
      e.registrarRebotePushParaTest(SyncMotivoNoCorrio.enCurso);
      expect(e.reintentoLockExternoArmadoParaTest, isFalse,
          reason: 'tope ×3: el cuarto rebote ya no arma');
    });

    test('el disparo con reclamable real intenta el push '
        '(sin sesión rebota a sinSesion y no re-arma)', () async {
      final e = SyncEngine.instance;
      await _insertarOp(uuid: 'b1');
      e.registrarRebotePushParaTest(SyncMotivoNoCorrio.enCurso);
      expect(e.reintentoLockExternoArmadoParaTest, isTrue);
      await e.dispararReintentoLockExternoParaTest();
      expect(e.intentosReintentoLockExternoParaTest, 1);
      // El push disparado es fire-and-forget: se le da su
      // cauce (sin sesión en este grupo, vuelve al instante).
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(e.reintentoLockExternoArmadoParaTest, isFalse,
          reason: 'el rebote por sinSesion no re-arma (E-3)');
      expect(e.pushPendienteTrasLockParaTest, isFalse);
    });
  });

  group('E-3 · camino real: el rebote durante un pull sube al '
      'soltar el candado', () {
    late _ServidorFalso servidor;

    setUpAll(() async {
      servidor = _ServidorFalso();
      LocalDb.nombreArchivoDbForzado = _dbReal;
      await servidor.arrancar();
      HttpOverrides.global = _RedirigirSupabase(servidor.puerto);
      await Supabase.initialize(
          url: AppConfig.supabaseUrl, publishableKey: 'dummy');
      await Supabase.instance.client.auth.signInWithPassword(
        email: 'jctr0602@ironbody.gym',
        password: 'clave-falsa-de-test',
      );
      expect(AuthService().loggedIn, isTrue);
    });

    tearDownAll(() async {
      await servidor.cerrar();
      HttpOverrides.global = null;
    });

    setUp(() async {
      servidor.reiniciar();
      SyncEngine.instance.limpiarReintentosPushParaTest();
      await _bdVacia(_dbReal);
    });

    tearDown(() {
      SyncEngine.instance.limpiarReintentosPushParaTest();
      SyncEngine.instance.cancelarBarridosDiferidosParaTest();
    });

    test('pushEnSegundoPlano durante el pull: la op sube tras '
        'el pull, como corrida solo_push del diario', () async {
      await _insertarOp(uuid: _uuidRed);

      final pullFut = SyncEngine.instance.pull();
      // El pull ya pidió su primer sync_estado (tiene el
      // candado y corre): el rebote es intra-isolate.
      await servidor.primerEstado;
      await Future<void>.delayed(const Duration(milliseconds: 150));
      SyncEngine.instance.pushEnSegundoPlano();

      final resPull = await pullFut;
      expect(resPull.corrio, isTrue,
          reason: 'motivo=${resPull.motivoNoCorrio}');

      // El push encadenado (200 ms tras soltar) sube la op.
      var subio = false;
      var enDiario = false;
      for (var i = 0; i < 50 && !(subio && enDiario); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        subio = servidor.eventos
            .any((e) => e.startsWith('post:') && e.contains(_uuidRed));
        if (subio && !enDiario) {
          final h = await DiarioSync.instance.historial();
          enDiario = h.any((c) => c.tipo == 'solo_push');
        }
      }
      expect(subio, isTrue,
          reason: 'la op rebotada subió sin esperar a otra '
              'acción del usuario ni al push horario');
      expect(enDiario, isTrue,
          reason: 'la corrida encadenada nace solo_push en el '
              'diario, fuera del candado del pull');
      final db = await LocalDb.instance.db;
      final rows = await db.query('ops_queue',
          columns: ['estado'],
          where: 'op_uuid = ?',
          whereArgs: [_uuidRed]);
      expect(rows.first['estado'], 'enviada',
          reason: 'subió y espera su confirmación (diferida)');
    });
  });
}

/// Doble con el sync_estado RETARDADO (700 ms por lectura): el
/// pull sostiene el candado varios segundos, como en campo.
class _ServidorFalso {
  HttpServer? _srv;
  final List<String> eventos = [];
  final Completer<void> _primerEstado = Completer<void>();

  int get puerto => _srv!.port;
  Future<void> get primerEstado => _primerEstado.future;

  Future<void> arrancar() async {
    _srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _srv!.listen(_atender);
  }

  Future<void> cerrar() async => _srv?.close(force: true);

  void reiniciar() {
    eventos.clear();
  }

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
            '"email":"jctr0602@ironbody.gym","aud":"authenticated"}')}'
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
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
        },
      };

  Future<void> _atender(HttpRequest req) async {
    final path = req.uri.path;
    final cuerpo = await utf8.decoder.bind(req).join();
    try {
      if (path == '/auth/v1/token') {
        return _responder(req, 200, _auth());
      }
      if (req.method == 'GET' && path == '/rest/v1/sync_estado') {
        if (!_primerEstado.isCompleted) _primerEstado.complete();
        await Future<void>.delayed(const Duration(milliseconds: 700));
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
      if (req.method == 'POST' &&
          path == '/rest/v1/rpc/op_aplicada_con_resultado_batch') {
        eventos.add('batch');
        return _responder(req, 200, '[]');
      }
      if (req.method == 'POST' && path == '/rest/v1/sync_ops') {
        final lista = jsonDecode(cuerpo) as List;
        final uuids = <String>[
          for (final r in lista) '${(r as Map)['op_uuid']}'
        ];
        eventos.add('post:$uuids');
        return _responder(req, 201, '[]');
      }
      if (req.method == 'GET') return _responder(req, 200, '[]');
      return _responder(req, 201, '[]');
    } catch (e) {
      return _responder(req, 500, {'error': '$e'});
    }
  }
}

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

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
  Future<HttpClientRequest> deleteUrl(Uri url) => _interno.deleteUrl(_u(url));
  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      _interno.head(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> headUrl(Uri url) => _interno.headUrl(_u(url));
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      _interno.patch(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) => _interno.patchUrl(_u(url));
}
