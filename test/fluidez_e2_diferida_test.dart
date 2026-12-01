/// 1.39 (Fluidez E-2, adjudicación Neon F-G1): confirmación
/// dirigida del emisor — en el push LIMPIO, el barrido inmediato
/// del Paso 3 se sustituye por dos barridos diferidos (25 s y
/// 65 s); en cualquier otro desenlace, el inmediato queda.
///
/// Contrato:
/// - La decisión pura (confirmacionDiferidaTrasPush) solo es
///   cierta en el caso limpio exacto: envío aceptado, sin
///   'enviada' previas, sin ambigüedad y sin fallo inequívoco.
/// - El armado es coalescido (re-armar reinicia los dos
///   temporizadores) y dispara a los 25 s y a los 65 s (reloj
///   falso, acción inyectada).
/// - Camino real (doble en proceso, con el puente aplicando a
///   los 3 s como su cadencia real): tras un push limpio la op
///   queda 'enviada' al volver push() — el Paso 3 del primer
///   _uploadOps quedó diferido (tras el POST corre un solo
///   batch en-corrida, el del segundo _uploadOps, que la ve
///   «en vuelo») — y el barrido diferido (barridoSiHayEnviadas,
///   lo que los temporizadores invocan) la confirma después
///   SIN escribir server_seq al alza.
/// - Con un desenlace ambiguo (POST → 500), el barrido
///   inmediato de siempre SÍ corre dentro del push.
library;

import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _dbFluidez = 'test_fluidez_e2.db';
const _uuidLimpia = 'fl000000-0000-4000-8000-000000000011';
const _uuidAmbigua = 'fl000000-0000-4000-8000-000000000012';

/// Doble de Supabase en proceso (misma forma que el de
/// fluidez_e1_paso1_test): registra 'batch:[uuids]' y
/// 'post:[uuids]' en orden; [fallarPost] convierte el POST a
/// sync_ops en un 500 ambiguo (la op NO llega al doble).
///
/// El puente del doble aplica con RETARDO ([retardoAplicacion]):
/// una op recibida solo se reporta 'aplicada' a la RPC pasado
/// ese tiempo — la cadencia real del puente (sleep 55), sin la
/// cual todo barrido inmediato parecería capaz de confirmar.
class _ServidorFalso {
  HttpServer? _srv;
  final Map<String, DateTime> opsEnServidor = {};
  final List<String> eventos = [];
  bool fallarPost = false;
  static const retardoAplicacion = Duration(seconds: 3);

  bool _aplicada(String uuid) {
    final recibida = opsEnServidor[uuid];
    return recibida != null &&
        DateTime.now().difference(recibida) >= retardoAplicacion;
  }

  int get puerto => _srv!.port;

  Future<void> arrancar() async {
    _srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _srv!.listen(_atender);
  }

  Future<void> cerrar() async => _srv?.close(force: true);

  void reiniciar() {
    opsEnServidor.clear();
    eventos.clear();
    fallarPost = false;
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
      if (req.method == 'POST' &&
          path == '/rest/v1/rpc/op_aplicada_con_resultado_batch') {
        final args = jsonDecode(cuerpo) as Map;
        final uuids = (args['p_uuids'] as List).map((e) => '$e').toList();
        eventos.add('batch:$uuids');
        return _responder(req, 200, [
          for (final u in uuids)
            if (_aplicada(u))
              {
                'op_uuid': u,
                'estado': 'aplicada',
                'resultado': {'ok': true},
                'error': null,
              }
        ]);
      }
      if (req.method == 'POST' && path == '/rest/v1/sync_ops') {
        final lista = jsonDecode(cuerpo) as List;
        final uuids = <String>[];
        for (final r in lista) {
          uuids.add('${(r as Map)['op_uuid']}');
        }
        eventos.add('post:$uuids');
        if (fallarPost) {
          return _responder(req, 500, {'message': 'boom ambiguo'});
        }
        final ahora = DateTime.now();
        for (final u in uuids) {
          opsEnServidor[u] = ahora;
        }
        return _responder(req, 201, '[]');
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

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, '$_dbFluidez$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<void> _insertarOp(String uuid) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'confirmar_entrega',
    'payload': jsonEncode({'cliente_id': 7}),
    'estado': 'pendiente',
    'creada_ts': '2026-11-24T20:00:00-05:00',
  });
}

Future<String?> _estadoDe(String uuid) async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('ops_queue',
      columns: ['estado'], where: 'op_uuid = ?', whereArgs: [uuid]);
  return rows.isEmpty ? null : rows.first['estado'] as String?;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final servidor = _ServidorFalso();

  group('E-2 · decisión pura', () {
    bool decide(
            {bool habia = false,
            bool aceptado = true,
            bool ambiguo = false,
            bool fallo = false}) =>
        SyncEngine.confirmacionDiferidaTrasPush(
          habiaEnviadas: habia,
          algunEnvioAceptado: aceptado,
          resultadoAmbiguo: ambiguo,
          falloInequivoco: fallo,
        );

    test('el caso limpio exacto difiere', () {
      expect(decide(), isTrue);
    });

    test('con enviadas previas NO difiere (barrido inmediato)', () {
      expect(decide(habia: true), isFalse);
    });

    test('con ambigüedad NO difiere', () {
      expect(decide(ambiguo: true), isFalse);
    });

    test('con fallo inequívoco NO difiere', () {
      expect(decide(fallo: true), isFalse);
    });

    test('sin envío aceptado NO difiere', () {
      expect(decide(aceptado: false), isFalse);
    });
  });

  group('E-2 · armado coalescido con reloj falso', () {
    tearDown(() {
      SyncEngine.instance.cancelarBarridosDiferidosParaTest();
    });

    test('dispara a los 25 s y a los 65 s, no antes', () {
      fakeAsync((async) {
        var disparos = 0;
        SyncEngine.instance.armarBarridosDiferidosParaTest(() async {
          disparos++;
        });
        async.elapse(const Duration(seconds: 24));
        expect(disparos, 0);
        async.elapse(const Duration(seconds: 1));
        expect(disparos, 1, reason: 'primer barrido a los 25 s');
        async.elapse(const Duration(seconds: 39));
        expect(disparos, 1);
        async.elapse(const Duration(seconds: 1));
        expect(disparos, 2, reason: 'segundo barrido a los 65 s');
        async.elapse(const Duration(minutes: 5));
        expect(disparos, 2, reason: 'no hay tercer barrido');
      });
    });

    test('re-armar coalesce: los temporizadores anteriores '
        'mueren y el conteo vuelve a empezar', () {
      fakeAsync((async) {
        var disparos = 0;
        final engine = SyncEngine.instance;
        engine.armarBarridosDiferidosParaTest(() async {
          disparos++;
        });
        async.elapse(const Duration(seconds: 20));
        engine.armarBarridosDiferidosParaTest(() async {
          disparos++;
        });
        // A los 25 s del primer armado NO dispara nada: el
        // segundo armado lo sustituyó.
        async.elapse(const Duration(seconds: 24));
        expect(disparos, 0);
        async.elapse(const Duration(seconds: 1));
        expect(disparos, 1,
            reason: 'dispara a los 25 s del ÚLTIMO armado');
        async.elapse(const Duration(seconds: 40));
        expect(disparos, 2);
      });
    });
  });

  group('E-2 · camino real de push contra el doble', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = _dbFluidez;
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
      SyncEngine.instance.cancelarBarridosDiferidosParaTest();
      await _bdVacia();
    });

    tearDown(() {
      // Los temporizadores reales de 25/65 s del push limpio no
      // deben sobrevivir al caso: barrerían contra la BD del
      // siguiente.
      SyncEngine.instance.cancelarBarridosDiferidosParaTest();
    });

    test('push limpio: la op queda enviada al volver y el '
        'barrido diferido la confirma sin tocar server_seq',
        () async {
      await _insertarOp(_uuidLimpia);
      final db = LocalDb.instance;
      await db.setMeta('server_seq', '500');

      final res = await SyncEngine.instance.push();
      expect(res.corrio, isTrue, reason: 'motivo=${res.motivoNoCorrio}');

      // El Paso 3 del PRIMER _uploadOps quedó sustituido: tras
      // el POST corre UN batch del barrido en-corrida — el del
      // segundo _uploadOps de _doPush, que ve la recién enviada
      // como «previa» y conserva su barrido de siempre (antes
      // de E-2 corrían DOS: el Paso 3 de cada llamada).
      // INT-G41-FINAL (contrato desplazado por G41 A5): tras el
      // barrido corre UN batch más, el _syncOpStatus que A5
      // sumó a la confirmación ligera post-push
      // (_doPullConfirmacion) para que el desenlace de las ops
      // llegue en el mismo viaje — no es el Paso 3 resucitado:
      // el conteo exacto es 2 y la op sigue 'enviada' al
      // volver. Y ese barrido en-corrida no confirma: el
      // puente del doble aplica a los 3 s, así que la op
      // sigue 'enviada' al volver push() — el hueco exacto
      // que tapan los diferidos.
      final idxPost = servidor.eventos
          .indexWhere((e) => e.startsWith('post:'));
      expect(idxPost, greaterThanOrEqualTo(0));
      final trasPost = servidor.eventos.sublist(idxPost + 1);
      expect(
          trasPost.where((e) => e.startsWith('batch:')).length, 2,
          reason: 'un barrido en-corrida (el del segundo '
              '_uploadOps) + el _syncOpStatus de la confirmación '
              'ligera (A5); el Paso 3 del primero quedó diferido');
      expect(await _estadoDe(_uuidLimpia), 'enviada');
      final serverSeqTrasPush = await db.getMeta('server_seq');

      // Pasado el retardo del puente, el barrido diferido (lo
      // que disparan los temporizadores de 25/65 s) confirma…
      await Future<void>.delayed(const Duration(seconds: 4));
      final barrido = await SyncEngine.instance.barridoSiHayEnviadas();
      expect(barrido.confirmadas, 1);
      expect(await _estadoDe(_uuidLimpia), 'aplicada');
      // …y NO escribe server_seq al alza (guarda G3 nº 21).
      expect(await db.getMeta('server_seq'), serverSeqTrasPush);
    });

    test('POST ambiguo (500): el barrido inmediato de siempre '
        'corre dentro del push', () async {
      servidor.fallarPost = true;
      await _insertarOp(_uuidAmbigua);

      final res = await SyncEngine.instance.push();
      expect(res.corrio, isTrue, reason: 'motivo=${res.motivoNoCorrio}');

      final idxPost = servidor.eventos
          .indexWhere((e) => e.startsWith('post:'));
      expect(idxPost, greaterThanOrEqualTo(0));
      final trasPost = servidor.eventos.sublist(idxPost + 1);
      expect(
          trasPost.where((e) => e.startsWith('batch:')), isNotEmpty,
          reason: 'con ambigüedad el barrido inmediato NO se '
              'sustituye: es la red F-10/S1.7');
    });
  });
}
