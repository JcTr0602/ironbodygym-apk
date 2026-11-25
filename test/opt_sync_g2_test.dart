/// 1.39 · Optimización de sync G2 (adjudicación N1 nº 13–17)
/// — CAZADOR de la compuerta por tabla:
///
/// La vista expone `tablas_seq` (MAX(sync_seq) vivo por
/// tabla; para no-admin, sin las claves solo-dueño y con
/// `__admin_seq_max`). En `_download`, una tabla global sana
/// cuyo seq del mapa no supera el cursor local se SALTA y su
/// watermark avanza a serverSeq (sin el avance, el ciclo no
/// completaría nunca). Excepciones que mandan sobre el mapa:
/// reseteada/en purga, wm_err_/wm_sinverificar_ no vacíos,
/// forzar_redescarga, secuencia propia (jamás), y la
/// desconfianza endurecida (serverSeq avanzó y ninguna
/// tabla global ni el auxiliar admin alcanza ese seq → se
/// pide todo). Sin mapa (400) = comportamiento de hoy.
///
/// Los borrados NO se saltan en esta tanda (decisión
/// conservadora registrada en el cierre: su bucle es la
/// garantía de las lápidas); G2-01 lo afirma.
///
/// Casos por el pull REAL contra un doble del contrato:
///  G2-01 mapa sano: solo se pide la tabla movida; las
///        demás avanzan su wm a serverSeq sin petición;
///        borrados e incidencias se piden igual.
///  G2-02 sin mapa (400): todo se pide como hoy.
///  G2-03 desconfianza: el mapa no explica el avance →
///        todo se pide aunque el mapa «cubría» una tabla.
///  G2-04 wm_err_ vigente: esa tabla se pide; otra sana no.
///  G2-05 forzar_redescarga: esa tabla se pide.
///  G2-06 entrenador: __admin_seq_max explica el avance y
///        la compuerta salta las tablas quietas del rol.
///  G2-07 tabla ausente del mapa: con wm > 0 NO se salta;
///        con wm = 0 y sin filas locales SÍ se salta.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

/// Peticiones que vio el doble (método + path + query).
final List<String> registro = [];

/// Perillas del doble.
Map<String, dynamic>? mapaServido;
bool mapaColumnaExiste = true;

String _jwtConExp(int exp, String email) {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  return '${b64('{"alg":"HS256","typ":"JWT"}')}'
      '.${b64('{"exp":$exp,"sub":"uuid-$email",'
          '"email":"$email","aud":"authenticated"}')}'
      '.firma';
}

Map<String, dynamic> _respuestaAuth(String email) {
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  final esAdmin = email.startsWith('jctr0602');
  return {
    'access_token': _jwtConExp(exp, email),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-falso',
    'user': {
      'id': 'uuid-$email',
      'email': email,
      'aud': 'authenticated',
      'app_metadata': {
        'provider': 'email',
        if (esAdmin) 'rol': 'admin' else 'rol': 'entrenador',
      },
      'user_metadata': <String, dynamic>{},
    },
  };
}

Future<HttpServer> _servidorFake() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      final cuerpo = await utf8.decoder.bind(req).join();
      registro.add('${req.method} $path?${req.uri.query}');
      res.headers.contentType = ContentType.json;
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        final email =
            (jsonDecode(cuerpo) as Map)['email'] as String? ?? '';
        res.write(jsonEncode(_respuestaAuth(email)));
      } else if (req.method == 'GET' &&
          path.endsWith('/rest/v1/sync_estado')) {
        final select = req.uri.queryParameters['select'] ?? '';
        if (select == 'tablas_seq') {
          if (!mapaColumnaExiste) {
            res.statusCode = 400;
            res.write(jsonEncode({
              'code': 'PGRST204',
              'message': "Could not find the 'tablas_seq' column",
            }));
          } else {
            res.write(jsonEncode([
              {'tablas_seq': mapaServido}
            ]));
          }
        } else if (select == 'actividad_seq') {
          res.write(jsonEncode([
            {'actividad_seq': 7}
          ]));
        } else if (select.contains('actividad_serie')) {
          res.write(jsonEncode([
            {'actividad_serie': <dynamic>[]}
          ]));
        } else if (select.contains('conteos')) {
          res.write(jsonEncode([
            {'conteos': <String, dynamic>{}}
          ]));
        } else {
          res.write(jsonEncode([
            {
              'id': 1,
              'server_seq': 500,
              'ajustes': <String, dynamic>{},
              'usuarios': <dynamic>[],
              if (select.contains(',actividad'))
                'actividad': <dynamic>[],
            }
          ]));
        }
      } else if (req.method == 'GET') {
        res.write('[]');
      } else if (req.method == 'POST') {
        res.statusCode = 201;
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

/// Reescribe SOLO el host de Supabase al servidor falso local
/// (mismo arnés que opt_sync_g1_test).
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
  Future<HttpClientRequest> postUrl(Uri url) =>
      _interno.postUrl(_u(url));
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
      await File(p.join(dir, 'test_opt_sync_g2.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
  // El manifiesto diario no es asunto de esta batería: se
  // sella como ya corrido hoy para que no meta su RPC.
  await LocalDb.instance.setMeta('ultimo_manifiesto', hoyHabanaIso());
  // Estado estacionario de un teléfono real: la purga v144
  // ya corrió (marca ''), así que ninguna tabla entra en
  // tablasPurga al arrancar. En una BD recién nacida las
  // marcas nacen '1' y la compuerta — correctamente — no
  // salta ninguna tabla purgable el primer ciclo.
  const purgables = [
    'clientes', 'pagos', 'pagos_diarios', 'suplementos',
    'ventas_suplementos', 'categorias_suplemento',
    'gympedia_articulos', 'turnos_apertura', 'adelantos',
    'nomina_liquidada', 'reservas', 'servicio_botes',
    'servicio_lotes', 'servicio_ventas', 'servicio_salidas',
    'servicio_agua_movimientos', 'servicio_compras',
    'servicio_pomos', 'gympedia_solicitudes',
    'permisos_bandeja', 'espejo_gympedia_borradores',
    'cliente_mediciones', 'cliente_congelaciones',
  ];
  for (final t in purgables) {
    await LocalDb.instance.setMeta('purga_v144_$t', '');
  }
}

bool _pidio(String tablaSup) =>
    registro.any((r) => r.contains('/rest/v1/$tablaSup?'));

/// Mapa «todo quieto» salvo clientes, que llegó a 500.
Map<String, dynamic> _mapaSano() => {
      'sync_clientes': 500,
      'sync_pagos': 0,
      'sync_gastos': 0,
      'sync_reservas': 0,
      'sync_ventas_suplementos': 0,
      'sync_borrados': 0,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = 'test_opt_sync_g2.db';
    server = await _servidorFake();
    HttpOverrides.global = _RedirigirSupabase(server.port);
    await Supabase.initialize(
        url: AppConfig.supabaseUrl, publishableKey: 'dummy');
  });

  tearDownAll(() async {
    HttpOverrides.global = null;
    await server.close(force: true);
  });

  setUp(() async {
    mapaServido = _mapaSano();
    mapaColumnaExiste = true;
    await _bdVacia();
    registro.clear();
    if (Supabase.instance.client.auth.currentSession == null ||
        !(AuthService().isAdmin)) {
      await Supabase.instance.client.auth.signOut();
      await Supabase.instance.client.auth.signInWithPassword(
        email: 'jctr0602@ironbody.gym',
        password: 'falso',
      );
    }
  });

  test(
      'G2-01 · mapa sano: solo se pide la tabla movida y las '
      'saltadas avanzan su wm a serverSeq', () async {
    expect(AuthService().isAdmin, isTrue);
    await SyncEngine.instance.pull();
    expect(_pidio('sync_clientes'), isTrue,
        reason: 'clientes se movió (mapa 500 > wm 0): se pide');
    expect(_pidio('sync_pagos'), isFalse,
        reason: 'pagos quieto (mapa 0 <= wm 0): se salta');
    expect(_pidio('sync_gastos'), isFalse);
    expect(_pidio('sync_reservas'), isFalse);
    expect(await LocalDb.instance.getWatermarkTabla('pagos'), 500,
        reason: 'al saltar, el wm avanza a serverSeq (nº 13): '
            'sin esto el ciclo no completaría nunca');
    expect(await LocalDb.instance.getWatermarkTabla('gastos'), 500);
    expect(_pidio('sync_borrados'), isTrue,
        reason: 'los borrados NO se saltan en esta tanda: su '
            'bucle es la garantía de las lápidas');
    expect(_pidio('sync_incidencias'), isTrue,
        reason: 'las de secuencia propia jamás se saltan');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('G2-02 · sin mapa (400): todo se pide como hoy', () async {
    mapaColumnaExiste = false;
    await SyncEngine.instance.pull();
    expect(_pidio('sync_pagos'), isTrue);
    expect(_pidio('sync_gastos'), isTrue);
    expect(_pidio('sync_reservas'), isTrue);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test(
      'G2-03 · desconfianza: el mapa no explica el avance y '
      'se pide todo', () async {
    await LocalDb.instance.setMeta('server_seq', '400');
    await LocalDb.instance.setWatermarkTabla('gastos', 450);
    mapaServido = {
      'sync_clientes': 450,
      'sync_gastos': 450,
      'sync_pagos': 0,
    };
    await SyncEngine.instance.pull();
    expect(_pidio('sync_gastos'), isTrue,
        reason: 'serverSeq 500 > local 400 y el máximo del '
            'mapa (450) no lo alcanza: el mapa puede estar '
            'rancio → se pide todo (nº 16)');
    expect(_pidio('sync_pagos'), isTrue);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('G2-04 · wm_err_ vigente: esa tabla se pide; otra sana no',
      () async {
    await LocalDb.instance.setMeta('wm_err_pagos', 'fallo previo');
    await SyncEngine.instance.pull();
    expect(_pidio('sync_pagos'), isTrue,
        reason: 'wm_err_ no vacío manda sobre el mapa (nº 14)');
    expect(_pidio('sync_gastos'), isFalse,
        reason: 'gastos sigue sano: se salta');
    expect(await LocalDb.instance.getWatermarkTabla('gastos'), 500);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('G2-05 · forzar_redescarga: esa tabla se pide', () async {
    await LocalDb.instance
        .setMeta('forzar_redescarga_gastos', '1');
    await SyncEngine.instance.pull();
    expect(_pidio('sync_gastos'), isTrue,
        reason: 'la re-descarga forzada manda sobre el mapa');
    expect(_pidio('sync_pagos'), isFalse);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test(
      'G2-06 · entrenador: __admin_seq_max explica el avance '
      'y la compuerta salta las quietas del rol', () async {
    await Supabase.instance.client.auth.signOut();
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'duany@ironbody.gym',
      password: 'falso',
    );
    expect(AuthService().isAdmin, isFalse);
    mapaServido = {
      'sync_clientes': 480,
      'sync_ventas_suplementos': 0,
      '__admin_seq_max': 500,
    };
    await SyncEngine.instance.pull();
    expect(_pidio('sync_clientes'), isTrue,
        reason: 'clientes se movió para el rol: se pide');
    expect(_pidio('sync_ventas_suplementos'), isFalse,
        reason: 'sin el auxiliar, el máximo visible (480) no '
            'explicaría serverSeq=500 y la desconfianza '
            'pediría todo; con él, la tabla quieta se salta');
    expect(
        await LocalDb.instance
            .getWatermarkTabla('ventas_suplementos'),
        500);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test(
      'G2-07 · ausente del mapa: con wm > 0 no se salta; con '
      'wm = 0 y sin filas sí', () async {
    await LocalDb.instance.setWatermarkTabla('gastos', 10);
    mapaServido = {
      'sync_clientes': 500,
      'sync_pagos': 0,
      // ni sync_gastos ni sync_reservas en el mapa
    };
    await SyncEngine.instance.pull();
    expect(_pidio('sync_gastos'), isTrue,
        reason: 'ausente con wm > 0: no se salta (no cegar '
            'F-8 ni olvidos tipo A-01)');
    expect(_pidio('sync_reservas'), isFalse,
        reason: 'ausente con wm = 0 y sin filas locales: '
            'nada que bajar ni que perder');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
