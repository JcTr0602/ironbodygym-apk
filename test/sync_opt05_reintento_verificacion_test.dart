/// Gestión 1.51 · SYNC-OPT-05 — UN reintento inmediato de la
/// verificación batch del Paso 1 de `_uploadOps` antes de
/// re-POSTear el lote.
///
/// Pliego: PASADA_EMBER_151.md (SYNC-OPT-05, VIVA) + casos A–E
/// de pasada_151/salida_D_push.md. Montaje como producción:
/// SyncEngine real contra un doble de Supabase en proceso
/// (patrón de actualizacion_135_convergencia_test) cuyo
/// endpoint de verificación (RPC `op_aplicada_con_resultado_batch`
/// + GET de respaldo a sync_ops) sigue un guión por caso.
///
/// El contador de «pasos lógicos» es el de intentos a la RPC:
/// cada paso lógico de `_resultadosOpsBatch` abre con la RPC
/// (su caída interna al GET es parte del MISMO paso, caso E).
/// El re-POST se cuenta en POST a /rest/v1/sync_ops, y
/// `rpcAntesDelPost` congela cuántos pasos de verificación
/// precedieron al primer re-POST (inmune al barrido del Paso 3,
/// que corre después del POST).
///
/// Casos: A) cuelga 1 vez y responde → 2 pasos, 0 re-POST;
/// B) cuelga 2 veces → 2 pasos, 1 re-POST, candidatas intactas;
/// C) SessionExpired → 1 paso, 0 re-POST; D) corte agotado →
/// sin reintento (por la costura verificarPaso1ParaTest, el
/// corte de push() nace fresco y no es guionizable desde el
/// doble); E) RPC cae pero el GET de respaldo responde →
/// verificación buena en 1 paso lógico, 0 re-POST.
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

int _contadorToken = 0;

String _jwtFalso() {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  _contadorToken++;
  return '${b64('{"alg":"HS256","typ":"JWT"}')}'
      '.${b64('{"exp":$exp,"sub":"uuid-dueno",'
          '"email":"jctr0602@ironbody.gym","aud":"authenticated"}')}'
      '.firma$_contadorToken';
}

Map<String, dynamic> _authPayload() => {
      'access_token': _jwtFalso(),
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'refresh-falso',
      'user': {
        'id': 'uuid-dueno',
        'aud': 'authenticated',
        'role': 'authenticated',
        'email': 'jctr0602@ironbody.gym',
        'app_metadata': {'provider': 'email', 'telegram_id': 735772141},
        'user_metadata': {},
        'created_at': '2026-01-01T00:00:00Z',
      },
    };

/// Doble de Supabase con el endpoint de verificación guionizado.
class _ServidorVerif {
  HttpServer? _srv;

  /// Guión de la RPC por intento sucesivo: 'falla' (500),
  /// 'ok' (200 con las filas de [aplicadas]), '401'.
  /// Agotado el guión se repite el último comportamiento.
  List<String> guionRpc = ['ok'];

  /// true: el GET de respaldo de sync_ops también falla (500).
  /// false: responde con [aplicadas] en formato GET.
  bool getFalla = true;

  /// uuid → fila de resultado que el servidor «conoce».
  final Map<String, Map<String, dynamic>> conocidas = {};

  int rpcIntentos = 0;
  int postOps = 0;
  int rpcAntesDelPost = -1;
  final List<String> posteadas = [];

  int get puerto => _srv!.port;

  void reiniciar({
    required List<String> guion,
    bool getFalla = true,
    Map<String, Map<String, dynamic>> conocidas = const {},
  }) {
    guionRpc = guion;
    this.getFalla = getFalla;
    this.conocidas
      ..clear()
      ..addAll(conocidas);
    rpcIntentos = 0;
    postOps = 0;
    rpcAntesDelPost = -1;
    posteadas.clear();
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

  String get _comportamientoRpc {
    if (guionRpc.isEmpty) return 'ok';
    final i = rpcIntentos - 1;
    return guionRpc[i < guionRpc.length ? i : guionRpc.length - 1];
  }

  Future<void> _atender(HttpRequest req) async {
    final path = req.uri.path;
    final q = req.uri.queryParameters;
    final cuerpo = await utf8.decoder.bind(req).join();
    try {
      if (path == '/auth/v1/token') {
        return _responder(req, 200, _authPayload());
      }
      if (req.method == 'POST' &&
          path == '/rest/v1/rpc/op_aplicada_con_resultado_batch') {
        rpcIntentos++;
        switch (_comportamientoRpc) {
          case 'falla':
            return _responder(req, 500, {'message': 'caída guionizada'});
          case '401':
            return _responder(req, 401, {'message': 'JWT expired'});
          default:
            final args = jsonDecode(cuerpo) as Map;
            final uuids = (args['p_uuids'] as List).cast<dynamic>();
            return _responder(req, 200, [
              for (final u in uuids)
                if (conocidas.containsKey('$u'))
                  {
                    'op_uuid': '$u',
                    'estado': conocidas['$u']!['estado'],
                    'resultado': conocidas['$u']!['resultado'],
                    'error': null,
                  }
            ]);
        }
      }
      if (req.method == 'GET' && path == '/rest/v1/sync_ops') {
        if (getFalla) {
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
                'aplicada': conocidas[u]!['estado'] == 'aplicada',
                'resultado': conocidas[u]!['resultado'],
              }
        ]);
      }
      if (req.method == 'POST' && path == '/rest/v1/sync_ops') {
        postOps++;
        if (rpcAntesDelPost < 0) rpcAntesDelPost = rpcIntentos;
        final lista = jsonDecode(cuerpo) as List;
        for (final r in lista) {
          posteadas.add('${(r as Map)['op_uuid']}');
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

String _ahoraIso() => DateTime.now().toIso8601String();

/// Op 'pendiente' CON historia de envío (intentos > 0): entra
/// en la verificación del Paso 1 (Fluidez E-1).
Future<void> _insertarPendienteConHistoria(String uuid) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'pago_mensual',
    'payload': jsonEncode({'cliente_id': 7}),
    'estado': 'pendiente',
    'intentos': 1,
    'creada_ts': _ahoraIso(),
  });
}

/// Candidata al destrabe F-10: 'enviada' vieja (> 2 min).
Future<void> _insertarEnviadaVieja(String uuid) async {
  final db = await LocalDb.instance.db;
  final vieja = DateTime.now()
      .subtract(const Duration(minutes: 10))
      .toIso8601String();
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'pago_mensual',
    'payload': jsonEncode({'cliente_id': 7}),
    'estado': 'enviada',
    'intentos': 1,
    'enviada_ts': vieja,
    'creada_ts': vieja,
  });
}

/// push() real + limpieza de los barridos diferidos que el
/// ciclo limpio arma (25/65 s): el singleton sobrevive a la
/// suite y un barrido tardío del caso anterior llamaría a la
/// RPC con el guión del caso siguiente, ensuciando los conteos.
Future<void> _push() async {
  try {
    await SyncEngine.instance.push(desdeForeground: true);
  } finally {
    SyncEngine.instance.cancelarBarridosDiferidosParaTest();
  }
}

Future<String?> _estadoDe(String uuid) async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('ops_queue',
      columns: ['estado'], where: 'op_uuid = ?', whereArgs: [uuid]);
  return rows.isEmpty ? null : rows.first['estado'] as String?;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final servidor = _ServidorVerif();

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
  });

  tearDownAll(() async {
    await servidor.cerrar();
    HttpOverrides.global = null;
  });

  test('A · la verificación cuelga 1 vez y responde: 2 pasos, '
      '0 re-POST y la op se resuelve por la verificación', () async {
    await _bdVacia();
    await _insertarPendienteConHistoria('op-a');
    servidor.reiniciar(
      guion: ['falla', 'ok'],
      conocidas: {
        'op-a': {
          'estado': 'aplicada',
          'resultado': {'ok': true},
        },
      },
    );
    await _push();
    expect(servidor.rpcIntentos, 2,
        reason: 'un intento + UN reintento (pasos lógicos)');
    expect(servidor.postOps, 0,
        reason: 'con la verificación buena no se re-POSTea');
    expect(await _estadoDe('op-a'), 'aplicada');
  });

  test('E · RPC cae pero el GET de respaldo responde: '
      'verificación buena en 1 paso lógico, 0 re-POST', () async {
    await _bdVacia();
    await _insertarPendienteConHistoria('op-e');
    servidor.reiniciar(
      guion: ['falla'],
      getFalla: false,
      conocidas: {
        'op-e': {
          'estado': 'aplicada',
          'resultado': {'ok': true},
        },
      },
    );
    await _push();
    expect(servidor.rpcIntentos, 1,
        reason: 'la caída RPC→GET es UN paso lógico: sin reintento');
    expect(servidor.postOps, 0);
    expect(await _estadoDe('op-e'), 'aplicada');
  });

  group('D · corte agotado (costura verificarPaso1ParaTest)', () {
    test('el corte se agota tras el 1er fallo: 1 paso, '
        'sin reintento y ok=false', () async {
      final corte = CorteManifiesto();
      var llamadas = 0;
      final r = await SyncEngine.instance.verificarPaso1ParaTest(
        ['op-d'],
        corte: corte,
        verificar: (uuids) async {
          llamadas++;
          // El transporte falso agota el corte AL fallar
          // (3 fallos de transporte seguidos, la regla del
          // propio CorteManifiesto).
          corte.registrarTransporte(false);
          corte.registrarTransporte(false);
          corte.registrarTransporte(false);
          throw Exception('red caída');
        },
      );
      expect(corte.agotado, isTrue);
      expect(llamadas, 1,
          reason: 'con el corte agotado no se inicia el reintento');
      expect(r.ok, isFalse,
          reason: 'sin evidencia: el llamador no degrada '
              'candidatas y su re-POST queda bajo la guarda '
              'de corte del bucle de lotes');
    });

    test('sin corte agotado el reintento sí corre (techo 1)',
        () async {
      var llamadas = 0;
      final r = await SyncEngine.instance.verificarPaso1ParaTest(
        ['op-d2'],
        corte: CorteManifiesto(),
        verificar: (uuids) async {
          llamadas++;
          throw Exception('red caída');
        },
      );
      expect(llamadas, 2, reason: 'un intento + un reintento');
      expect(r.ok, isFalse);
    });

    test('conjunto vacío: ni verificación ni reintento', () async {
      var llamadas = 0;
      final r = await SyncEngine.instance.verificarPaso1ParaTest(
        const [],
        verificar: (uuids) async {
          llamadas++;
          return {};
        },
      );
      expect(llamadas, 0);
      expect(r.ok, isTrue);
    });

    test('SessionExpired en el 1er intento: se relanza '
        'sin reintento', () async {
      var llamadas = 0;
      await expectLater(
        SyncEngine.instance.verificarPaso1ParaTest(
          ['op-d3'],
          verificar: (uuids) async {
            llamadas++;
            throw SessionExpired();
          },
        ),
        throwsA(isA<SessionExpired>()),
      );
      expect(llamadas, 1);
    });
  });

  test('B · la verificación cuelga 2 veces: 2 pasos, 1 re-POST '
      'y la candidata NO se degrada sin evidencia', () async {
    await _bdVacia();
    await _insertarPendienteConHistoria('op-b');
    await _insertarEnviadaVieja('op-b-candidata');
    servidor.reiniciar(guion: ['falla', 'falla']);
    await _push();
    expect(servidor.rpcAntesDelPost, 2,
        reason: 'dos pasos lógicos antes de decidir el reenvío');
    expect(servidor.postOps, 1, reason: 'un solo re-POST del lote');
    expect(servidor.posteadas, ['op-b'],
        reason: 'solo sale la pendiente; la candidata no se '
            'degrada ni se reenvía sin evidencia');
    expect(await _estadoDe('op-b-candidata'), 'enviada',
        reason: 'sin verificación no hay destrabe (seguro de hoy)');
  });

  // El caso C va ÚLTIMO a propósito: la sesión muerta hace
  // que el motor retire la sesión local (_sesionVencida), y
  // ningún caso posterior podría correr su push.
  test('C · SessionExpired en la verificación: 1 paso lógico, '
      '0 re-POST, la op queda intacta', () async {
    await _bdVacia();
    await _insertarPendienteConHistoria('op-c');
    servidor.reiniciar(guion: ['401']);
    try {
      await _push();
    } catch (_) {
      // La sesión muerta sale como excepción del ciclo
      // (push la relanza tras persistir el error): lo que
      // fija el caso son los conteos y el estado local.
    }
    // 1 paso LÓGICO = 2 golpes HTTP a la RPC: _reqAuth, ante
    // el primer 401, refresca el token y reintenta la
    // petición UNA vez antes de declarar SessionExpired.
    // Si OPT-05 reintentara ante la sesión muerta, habría
    // un segundo paso lógico: 4 golpes.
    expect(servidor.rpcIntentos, 2,
        reason: 'un solo paso lógico (golpe + reintento de '
            'auth interno); la sesión no paga el reintento '
            'de OPT-05');
    expect(servidor.postOps, 0,
        reason: 'contra la sesión muerta no se re-POSTea');
    expect(await _estadoDe('op-c'), 'pendiente');
  });
}
