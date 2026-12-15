/// Gestión 1.51 · SYNC-OPT-01 REDUCIDA — rescate de
/// «enviada» huérfanas: el residuo que la PASADA_EMBER_151
/// dejó vivo tras constatar que el destrabe F-10 ya rescata
/// en automático a la población normal.
///
/// Residuo cubierto (PASADA L29-89 + salida_A_opt01):
/// 1. `enviada_ts` ilegible → candidata a verificar en AMBAS
///    vías (la pura `enviadaDebeResetear` del destrabe
///    automático y el SQL de `_forzarAtascadas`); la
///    degradación sigue gateada por la verificación.
/// 2. Afloramiento de lectura en Salud: 'enviada' de >24 h
///    que ningún ciclo degrada (el servidor la mantiene
///    «pendiente») aparece con uuid y edad. Sin reenvío ni
///    cancelación automáticos.
/// 3. Garantía huérfana-sola: las candidatas disparan el
///    Paso 1 aunque no haya ninguna op 'pendiente'.
/// 4. Gate de grep (contrato de fuente): ningún camino de
///    producción es pull-only sin confirmación — scope
///    empuja (_doPush) y pull() confirma enviadas
///    (barridoSiHayEnviadas).
///
/// Casos del pliego: 1 (huérfana sola por run automático),
/// 2 (por push del FGS), 3 (ilegible automática), 4 (ilegible
/// pero aplicada en servidor: 0 reenvíos), 5 (servidor
/// «pendiente» perpetuo: ni automática ni forzada la
/// degradan; aflora en Salud), 6 (otro usuario: invisible
/// para la sesión ajena, rescatada por su dueño), 7
/// (verificación COLGADA: el ciclo termina acotado por los
/// timeouts del contrato OPT-05, 0 degradaciones; al ciclo
/// siguiente se rescata), 8 (carrera run+push sobre la
/// misma BD: una sola aplicación), 10 (regresión ts NULL).
/// El caso 9 (ventana pre-marcado) queda documentado como
/// NO-OPT-01 en la pasada y no se construye.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/salud_sync.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

int _contadorToken = 0;

String _jwtFalso(String sub) {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  _contadorToken++;
  return '${b64('{"alg":"HS256","typ":"JWT"}')}'
      '.${b64('{"exp":$exp,"sub":"$sub",'
          '"email":"x@ironbody.gym","aud":"authenticated"}')}'
      '.firma$_contadorToken';
}

/// Doble de Supabase: la verificación sigue un modo por caso
/// y lo POSTeado pasa a constar como aplicado (como hace el
/// puente: POST aceptado → la op consta aplicada).
class _ServidorHuerfanas {
  HttpServer? _srv;

  /// 'ok' | 'falla' (500 en RPC y GET) | 'cuelga' (la RPC no
  /// responde nunca; el GET de respaldo sí falla rápido).
  String modoVerificacion = 'ok';

  /// uuid → estado que el servidor reporta ('aplicada' |
  /// 'pendiente'). Lo POSTeado se añade como 'aplicada'.
  final Map<String, String> conocidas = {};
  final List<String> posteadas = [];
  int postOps = 0;

  int get puerto => _srv!.port;

  void reiniciar({
    String modo = 'ok',
    Map<String, String> conocidas = const {},
  }) {
    modoVerificacion = modo;
    this.conocidas
      ..clear()
      ..addAll(conocidas);
    posteadas.clear();
    postOps = 0;
  }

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

  Map<String, dynamic> _authPayload(String email) {
    final sub = email.startsWith('otro') ? 'uuid-otro' : 'uuid-dueno';
    return {
      'access_token': _jwtFalso(sub),
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'refresh-falso',
      'user': {
        'id': sub,
        'aud': 'authenticated',
        'role': 'authenticated',
        'email': email,
        'app_metadata': {'provider': 'email', 'telegram_id': 735772141},
        'user_metadata': {},
        'created_at': '2026-01-01T00:00:00Z',
      },
    };
  }

  List<Map<String, dynamic>> _filasRpc(List<dynamic> uuids) => [
        for (final u in uuids)
          if (conocidas.containsKey('$u'))
            {
              'op_uuid': '$u',
              'estado': conocidas['$u'],
              'resultado': {'ok': true},
              'error': null,
            }
      ];

  Future<void> _atender(HttpRequest req) async {
    final path = req.uri.path;
    final q = req.uri.queryParameters;
    final cuerpo = await utf8.decoder.bind(req).join();
    try {
      if (path == '/auth/v1/token') {
        var email = 'jctr0602@ironbody.gym';
        try {
          final d = jsonDecode(cuerpo);
          if (d is Map && d['email'] != null) email = '${d['email']}';
        } catch (_) {}
        return _responder(req, 200, _authPayload(email));
      }
      if (req.method == 'POST' &&
          path == '/rest/v1/rpc/op_aplicada_con_resultado_batch') {
        if (modoVerificacion == 'cuelga') {
          // Request que NUNCA se responde: el cliente sale
          // por su timeout de 20 s (contrato OPT-05).
          await Completer<void>().future;
          return;
        }
        if (modoVerificacion == 'falla') {
          return _responder(req, 500, {'message': 'caída guionizada'});
        }
        final args = jsonDecode(cuerpo) as Map;
        return _responder(
            req, 200, _filasRpc((args['p_uuids'] as List).cast<dynamic>()));
      }
      if (req.method == 'GET' && path == '/rest/v1/sync_ops') {
        if (modoVerificacion != 'ok') {
          return _responder(req, 500, {'message': 'caída guionizada'});
        }
        final filtro = q['op_uuid'] ?? '';
        final uuids = <String>[];
        if (filtro.startsWith('in.(')) {
          uuids.addAll(filtro
              .substring(4, filtro.length - 1)
              .split(',')
              .map((e) => e.replaceAll('"', '').trim()));
        } else if (filtro.startsWith('eq.')) {
          uuids.add(filtro.substring(3));
        }
        return _responder(req, 200, [
          for (final u in uuids)
            if (conocidas.containsKey(u))
              {
                'op_uuid': u,
                'aplicada': conocidas[u] == 'aplicada',
                'resultado': {'ok': true},
              }
        ]);
      }
      if (req.method == 'POST' && path == '/rest/v1/sync_ops') {
        postOps++;
        final lista = jsonDecode(cuerpo) as List;
        for (final r in lista) {
          final u = '${(r as Map)['op_uuid']}';
          posteadas.add(u);
          conocidas[u] = 'aplicada';
        }
        return _responder(req, 201, '[]');
      }
      if (req.method == 'GET' && path == '/rest/v1/sync_estado') {
        final select = q['select'] ?? '';
        if (select.contains('actividad_serie')) {
          return _responder(req, 200, [
            {'actividad_serie': <dynamic>[]}
          ]);
        }
        if (select.contains('conteos')) {
          return _responder(req, 200, [
            {'conteos': <String, dynamic>{}}
          ]);
        }
        return _responder(req, 200, [
          {
            'id': 1,
            'server_seq': 0,
            'ajustes': <String, dynamic>{},
            'usuarios': <dynamic>[],
            'actividad': <dynamic>[],
          }
        ]);
      }
      if (path == '/rest/v1/rpc/sync_manifiesto') {
        return _responder(req, 404, {'message': 'no implementada'});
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
  Future<HttpClientRequest> delete(
          String host, int port, String path) =>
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
  Future<HttpClientRequest> patch(
          String host, int port, String path) =>
      _interno.patch(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _interno.patchUrl(_u(url));
}

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'ironbody.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<void> _insertarEnviada(
  String uuid, {
  required String? enviadaTs,
  String? userId,
}) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'pago_mensual',
    'payload': jsonEncode({'cliente_id': 7}),
    'estado': 'enviada',
    'intentos': 1,
    if (enviadaTs != null) 'enviada_ts': enviadaTs,
    if (userId != null) 'user_id': userId,
    'creada_ts': DateTime.now()
        .subtract(const Duration(days: 3))
        .toIso8601String(),
  });
}

String _tsHace(Duration d) =>
    DateTime.now().subtract(d).toIso8601String();

Future<String?> _estadoDe(String uuid) async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('ops_queue',
      columns: ['estado'], where: 'op_uuid = ?', whereArgs: [uuid]);
  return rows.isEmpty ? null : rows.first['estado'] as String?;
}

Future<void> _push() async {
  try {
    await SyncEngine.instance.push(desdeForeground: true);
  } finally {
    SyncEngine.instance.cancelarBarridosDiferidosParaTest();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final servidor = _ServidorHuerfanas();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    await servidor.arrancar();
    HttpOverrides.global = _RedirigirSupabase(servidor.puerto);
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: 'test-anon-key',
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'jctr0602@ironbody.gym',
      password: 'test',
    );
    expect(AuthService().loggedIn, isTrue);
    expect(AuthService().userId, 'uuid-dueno');
  });

  tearDownAll(() async {
    await servidor.cerrar();
    HttpOverrides.global = null;
  });

  group('la decisión pura (vía automática)', () {
    final corte = DateTime.now()
            .subtract(const Duration(minutes: 2))
            .millisecondsSinceEpoch;
    test('ilegible → candidata a verificar (LA fijación)', () {
      expect(enviadaDebeResetear('basura', corte), isTrue);
      expect(enviadaDebeResetear('no-es-una-fecha', corte), isTrue);
    });
    test('NULL → candidata (regresión del caso 10, ya pasaba)',
        () {
      expect(enviadaDebeResetear(null, corte), isTrue);
    });
    test('legible vieja → candidata; legible reciente → no', () {
      expect(
          enviadaDebeResetear(_tsHace(const Duration(minutes: 10)),
              corte),
          isTrue);
      expect(
          enviadaDebeResetear(
              _tsHace(const Duration(seconds: 30)), corte),
          isFalse);
    });
  });

  group('la vía manual (SQL de _forzarAtascadas, costura '
      'reactivarAtascadasVerificadas)', () {
    test('ilegible desconocida: se degrada tras verificar',
        () async {
      await _bdVacia();
      await _insertarEnviada('op-sql-ilegible', enviadaTs: 'basura');
      final n = await SyncEngine.instance
          .reactivarAtascadasVerificadas(verificar: (u) async => {});
      expect(n, 1,
          reason: 'el SQL debe cazar el ts ilegible '
              '(strftime NULL) como candidata');
      expect(await _estadoDe('op-sql-ilegible'), 'pendiente');
    });
    test('ilegible pero aplicada en servidor: se resuelve, '
        'no se degrada', () async {
      await _bdVacia();
      await _insertarEnviada('op-sql-aplicada', enviadaTs: 'basura');
      final n = await SyncEngine.instance.reactivarAtascadasVerificadas(
        verificar: (u) async => {
          'op-sql-aplicada': (
            estado: 'aplicada',
            resultado: {'ok': true},
            error: null,
          ),
        },
      );
      expect(n, 0);
      expect(await _estadoDe('op-sql-aplicada'), 'aplicada');
    });
  });

  test('1 · huérfana sola, ciclo automático run(forzar:false): '
      'reenviada 1 vez en ese ciclo y resuelta', () async {
    await _bdVacia();
    await _insertarEnviada('op-huerfana',
        enviadaTs: _tsHace(const Duration(minutes: 10)));
    servidor.reiniciar();
    try {
      await SyncEngine.instance.run();
    } finally {
      SyncEngine.instance.cancelarBarridosDiferidosParaTest();
    }
    expect(servidor.posteadas, ['op-huerfana'],
        reason: 'sin ninguna pendiente, la candidata sola '
            'dispara el Paso 1 y su reenvío en el mismo ciclo');
    expect(await _estadoDe('op-huerfana'), 'aplicada');
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('2 · lo mismo por push(desdeForeground:true) (camino '
      'del FGS)', () async {
    await _bdVacia();
    await _insertarEnviada('op-huerfana-fgs',
        enviadaTs: _tsHace(const Duration(minutes: 10)));
    servidor.reiniciar();
    await _push();
    expect(servidor.posteadas, ['op-huerfana-fgs']);
    expect(await _estadoDe('op-huerfana-fgs'), 'aplicada');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('3 · ilegible en ciclo automático: rescatada', () async {
    await _bdVacia();
    await _insertarEnviada('op-ilegible', enviadaTs: 'basura');
    servidor.reiniciar();
    await _push();
    expect(servidor.posteadas, ['op-ilegible']);
    expect(await _estadoDe('op-ilegible'), 'aplicada');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('4 · ilegible pero aplicada en servidor: resuelta '
      'con 0 reenvíos', () async {
    await _bdVacia();
    await _insertarEnviada('op-ilegible-ok', enviadaTs: 'basura');
    servidor.reiniciar(conocidas: {'op-ilegible-ok': 'aplicada'});
    await _push();
    expect(servidor.postOps, 0,
        reason: 'la candidata ilegible se VERIFICA: si el '
            'servidor la conoce, no se degrada ni se reenvía');
    expect(await _estadoDe('op-ilegible-ok'), 'aplicada');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('10 · regresión ts NULL: rescatada en automático',
      () async {
    await _bdVacia();
    await _insertarEnviada('op-nula', enviadaTs: null);
    servidor.reiniciar();
    await _push();
    expect(servidor.posteadas, ['op-nula']);
    expect(await _estadoDe('op-nula'), 'aplicada');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('5 · servidor «pendiente» perpetuo (72 h): ni el '
      'automático ni el forzado la degradan, 0 reenvíos, y '
      'aflora en Salud con uuid y edad', () async {
    await _bdVacia();
    await _insertarEnviada('op-perpetua',
        enviadaTs: _tsHace(const Duration(hours: 72)));
    servidor.reiniciar(conocidas: {'op-perpetua': 'pendiente'});
    await _push();
    expect(await _estadoDe('op-perpetua'), 'enviada');
    expect(servidor.postOps, 0);
    final salud = await cargarSaludSync();
    final aflora =
        salud.enviadasAtascadas.where((e) => e.uuid == 'op-perpetua');
    expect(aflora, hasLength(1),
        reason: 'la perpetua aparece en la foto de Salud');
    expect(aflora.single.edad, isNotNull);
    expect(aflora.single.edad!.inHours, greaterThanOrEqualTo(71));
    try {
      await SyncEngine.instance.run(forzar: true);
    } finally {
      SyncEngine.instance.cancelarBarridosDiferidosParaTest();
    }
    expect(await _estadoDe('op-perpetua'), 'enviada',
        reason: 'ni forzando: degradarla la haría cancelable '
            'con el cobro vivo en el puente');
    expect(servidor.postOps, 0);
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('7 · verificación COLGADA: el ciclo termina acotado, '
      '0 degradaciones; al ciclo siguiente se rescata',
      () async {
    await _bdVacia();
    await _insertarEnviada('op-colgada',
        enviadaTs: _tsHace(const Duration(minutes: 10)));
    servidor.reiniciar(modo: 'cuelga');
    await _push();
    expect(await _estadoDe('op-colgada'), 'enviada',
        reason: 'sin verificación no se degrada ninguna');
    expect(servidor.postOps, 0);
    servidor.reiniciar();
    await _push();
    expect(servidor.posteadas, ['op-colgada']);
    expect(await _estadoDe('op-colgada'), 'aplicada');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('8 · carrera run+push sobre la misma BD: una sola '
      'aplicación en el servidor', () async {
    await _bdVacia();
    await _insertarEnviada('op-carrera',
        enviadaTs: _tsHace(const Duration(minutes: 10)));
    servidor.reiniciar();
    try {
      await Future.wait([
        SyncEngine.instance.run(),
        SyncEngine.instance.push(desdeForeground: true),
      ]);
    } finally {
      SyncEngine.instance.cancelarBarridosDiferidosParaTest();
    }
    expect(servidor.posteadas.where((u) => u == 'op-carrera'),
        hasLength(1),
        reason: 'el candado serializa: un solo reenvío');
    expect(await _estadoDe('op-carrera'), 'aplicada');
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('4b · gate de grep: ningún camino de producción es '
      'pull-only sin confirmación de enviadas', () {
    final sync = File('lib/sync.dart').readAsStringSync();
    String cuerpo(String firma, int largo) {
      final i = sync.indexOf(firma);
      expect(i, isNonNegative, reason: 'no se encontró: $firma');
      return sync.substring(i, i + largo);
    }

    // sincronizarScope* SÍ empuja: el destrabe F-10 le alcanza.
    final scope = cuerpo('sincronizarScopeDetallado(', 9000);
    expect(scope, contains('await _doPush()'),
        reason: 'el scope pasa por _uploadOps: no es pull-only');
    // pull() no empuja (por diseño), pero confirma las
    // enviadas contra el servidor en el mismo ciclo.
    final pull = cuerpo('Future<SyncResultado> pull(', 9000);
    expect(pull, contains('barridoSiHayEnviadas()'),
        reason: 'pull confirma enviadas aunque no re-POSTee');
  });

  // El caso 6 va ÚLTIMO: cambia la sesión al dueño de la op.
  test('6 · op de otro usuario: la sesión ajena no la toca; '
      'su dueño la rescata al entrar', () async {
    await _bdVacia();
    await _insertarEnviada('op-ajena',
        enviadaTs: _tsHace(const Duration(minutes: 10)),
        userId: 'uuid-otro');
    servidor.reiniciar();
    await _push();
    expect(servidor.postOps, 0,
        reason: 'ningún POST bajo la sesión de otro');
    expect(await _estadoDe('op-ajena'), 'enviada');
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'otro@ironbody.gym',
      password: 'test',
    );
    expect(AuthService().userId, 'uuid-otro');
    await _push();
    expect(servidor.posteadas, ['op-ajena']);
    expect(await _estadoDe('op-ajena'), 'aplicada');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
