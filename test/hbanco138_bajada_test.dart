/// H-BANCO-138-1 (banco Android real, 1.38): la bajada de un
/// entrenador NUNCA sellaba y las tumbas se quedaban sin aplicar.
///
/// Mecanismo 1 (el bloqueante): la guarda H-02 congela el
/// watermark de una tabla TRONCAL pedida desde 0 cuando el
/// servidor devuelve 0 filas. Pensada para la vista completa
/// del dueño (ahí una troncal vacía = RLS degradado), también
/// congelaba la vista del ENTRENADOR, que es parcial por
/// diseño: pagos_diarios y ventas_suplementos solo traen lo
/// suyo y para un entrenador sin actividad están legítimamente
/// vacías. Su cursor quedaba en 0 para siempre →
/// getWatermarkMinimo = 0 → «Sin confirmar» y «La descarga
/// quedó incompleta» en cada ciclo, sin tabla nombrada.
///
/// Mecanismo 2: la pasada de borrados va ÚLTIMA en _download y
/// el corte compartido de la corrida (cortacircuitos de 3
/// fallos de transporte) la cortaba en seco: con red hostil,
/// las eliminaciones del dueño no se intentaban ciclo tras
/// ciclo. La primera página de tumbas ahora se intenta siempre.
///
/// Servidor falso sintético (patrón de la casa). Discriminantes:
/// sobre el código sin corregir, el test 1 deja el mínimo en 0
/// y el test 3 no aplica la tumba; el test 2 vigila que la
/// guarda del dueño SIGUE viva (y ahora nombra la tabla).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';
const _serverSeq = 500;

/// Filas por tabla REST (nombre sync_*). Vacío = tabla vacía.
Map<String, List<Map<String, dynamic>>> filasPorTabla = {};

/// Tumbas que publica sync_borrados.
List<Map<String, dynamic>> filasBorrados = [];

/// Fallos de transporte (HTTP 500 de pasarela: la
/// clasificación de la casa lo cuenta como «sin respuesta
/// útil») que le quedan por inyectar a las tablas espejo
/// (nunca a sync_estado ni a sync_borrados).
int fallosTransporteRestantes = 0;

Map<String, dynamic> _fila(int id, int seq,
        [Map<String, dynamic>? data]) =>
    {
      'id': id,
      'data': data ?? {'id': id, 'nombre': 'Fila $id'},
      'sync_seq': seq,
    };

void _semillaBase() {
  filasPorTabla = {
    'sync_clientes': [_fila(1, 10), _fila(2, 20)],
    'sync_pagos': [
      _fila(50, 30, {'id': 50, 'cliente_id': 1, 'monto': 2000})
    ],
  };
  filasBorrados = [];
  fallosTransporteRestantes = 0;
}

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
  final esDueno = email.startsWith('jctr0602');
  return {
    'access_token': esDueno
        ? _jwt('uuid-dueno', email,
            {'rol': 'admin', 'telegram_id': 735772141})
        : _jwt('73a223cb-1dc8-42a8-85a2-33e8ee18d1b0', email,
            {'telegram_id': 0}),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-falso',
    'user': {
      'id': esDueno
          ? 'uuid-dueno'
          : '73a223cb-1dc8-42a8-85a2-33e8ee18d1b0',
      'email': email,
      'aud': 'authenticated',
      'app_metadata': esDueno
          ? {'rol': 'admin', 'telegram_id': 735772141}
          : {'telegram_id': 0},
      'user_metadata': <String, dynamic>{},
    },
  };
}

List<Map<String, dynamic>> _filtrar(
    List<Map<String, dynamic>> filas, Uri uri) {
  var rows = List<Map<String, dynamic>>.from(filas);
  for (final s in uri.queryParametersAll['sync_seq'] ?? []) {
    if (s.startsWith('gt.')) {
      final n = int.parse(s.substring(3));
      rows = rows.where((r) => ((r['sync_seq'] ?? 0) as num) > n).toList();
    } else if (s.startsWith('lte.')) {
      final n = int.parse(s.substring(4));
      rows = rows.where((r) => ((r['sync_seq'] ?? 0) as num) <= n).toList();
    }
  }
  rows.sort((a, b) =>
      ((a['sync_seq'] ?? 0) as num).compareTo((b['sync_seq'] ?? 0) as num));
  final limite = int.tryParse(uri.queryParameters['limit'] ?? '');
  if (limite != null && rows.length > limite) {
    rows = rows.sublist(0, limite);
  }
  return rows;
}

Future<HttpServer> _servidorFake() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final path = req.uri.path;
    if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
      final cuerpo = await utf8.decoder.bind(req).join();
      final email =
          (jsonDecode(cuerpo) as Map)['email'] as String? ?? '';
      final res = req.response;
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(_respuestaAuth(email)));
      await res.close();
      return;
    }
    final res = req.response;
    try {
      if (req.method == 'GET' && path.startsWith('/rest/v1/')) {
        final tabla = path.substring('/rest/v1/'.length);
        res.headers.contentType = ContentType.json;
        if (tabla == 'sync_estado') {
          res.write(jsonEncode([
            {
              'id': 1,
              'server_seq': _serverSeq,
              'ajustes': <String, dynamic>{},
              'usuarios': [],
              'actividad': [],
            }
          ]));
        } else if (tabla == 'sync_borrados') {
          res.write(jsonEncode(_filtrar(filasBorrados, req.uri)));
        } else {
          if (fallosTransporteRestantes > 0) {
            fallosTransporteRestantes--;
            res.statusCode = 500;
            res.write('{"message":"boom transporte"}');
            return; // el finally cierra la respuesta
          }
          final rows = _filtrar(filasPorTabla[tabla] ?? [], req.uri);
          final prefer = req.headers.value('prefer') ?? '';
          if (prefer.contains('count=exact')) {
            res.headers.set('content-range',
                rows.isEmpty ? '*/0' : '0-${rows.length - 1}/${rows.length}');
          }
          res.write(jsonEncode(rows));
        }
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

Future<void> _entrarComo(String email) async {
  final clave = 'clave'.split('').reversed.join();
  await Supabase.instance.client.auth
      .signInWithPassword(email: email, password: clave);
}

Future<void> _bdVacia() async {
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  await db.delete('ops_queue');
  await db.delete('meta');
  await LocalDb.instance.setWatermarkTabla('borrados', 0);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    server = await _servidorFake();
    HttpOverrides.global = _RedirigirSupabase(server.port);
    await Supabase.initialize(
        url: AppConfig.supabaseUrl, publishableKey: 'dummy');
  });

  tearDownAll(() async {
    await server.close(force: true);
    HttpOverrides.global = null;
  });

  setUp(() async {
    _semillaBase();
    await _bdVacia();
  });

  test(
      'HB-1: el entrenador con troncales legítimamente vacías '
      'SÍ sella la bajada', () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    expect(AuthService().isAdmin, isFalse);
    final db = LocalDb.instance;
    await SyncEngine.instance.pull();
    // Las dos troncales de su vista parcial están vacías en el
    // servidor (0 filas): su cursor avanza como el de cualquier
    // tabla tranquila y el mínimo del rol alcanza la foto.
    expect(await db.getWatermarkTabla('pagos_diarios'), _serverSeq,
        reason: 'pagos_diarios vacío para el rol no debe '
            'congelar el cursor (H-BANCO-138-1)');
    expect(await db.getWatermarkTabla('ventas_suplementos'),
        _serverSeq);
    expect(await db.getWatermarkMinimo(esAdmin: false), _serverSeq,
        reason: 'el mínimo del entrenador debe alcanzar el '
            'server_seq: si no, cicloCompleto es falso para '
            'siempre y la app dice «descarga incompleta»');
    expect(await db.getMeta('last_pull_ok'), isNotNull);
  }, timeout: const Timeout(Duration(seconds: 120)));

  test(
      'HB-2: con el cortacircuitos disparado, la primera página '
      'de tumbas se intenta igual y la tumba se aplica',
      () async {
    await _entrarComo('pruebabanco@ironbody.gym');
    final db = LocalDb.instance;
    final raw = await db.db;
    // Cliente vivo en el espejo; el dueño ya lo borró en el
    // servidor y la tumba está publicada.
    await raw.insert('clientes', {
      'id': 777,
      'data': jsonEncode({'id': 777, 'nombre': 'Borrable'}),
      'sync_seq': 40,
    });
    filasBorrados = [
      {'entidad': 'clientes', 'entidad_id': 777, 'sync_seq': 400},
    ];
    // Tres fallos de transporte seguidos en las primeras
    // tablas: el cortacircuitos de la corrida salta y el resto
    // del bucle de tablas se corta (como en la red del banco).
    fallosTransporteRestantes = 3;
    await SyncEngine.instance.run();
    final queda = await raw.query('clientes', where: 'id = 777');
    expect(queda, isEmpty,
        reason: 'la tumba del 777 debe aplicarse aunque el '
            'corte de la corrida esté agotado (H-BANCO-138-1)');
    expect(await db.getWatermarkTabla('borrados'), 400);
  }, timeout: const Timeout(Duration(seconds: 180)));

  test(
      'HB-3: el dueño con una troncal vacía SIGUE protegido '
      'por H-02 (la guarda no se desactiva, solo se acota al '
      'rol)', () async {
    await _entrarComo('jctr0602@ironbody.gym');
    expect(AuthService().isAdmin, isTrue);
    // Vista completa con clientes vacío: para el dueño eso sí
    // es la señal de RLS degradado que H-02 protege.
    filasPorTabla['sync_clientes'] = [];
    final db = LocalDb.instance;
    await SyncEngine.instance.pull();
    expect(await db.getWatermarkTabla('clientes'), 0,
        reason: 'H-02 sigue viva para la vista completa: el '
            'cursor de la troncal vacía no avanza');
    expect(await db.getWatermarkMinimo(esAdmin: true), 0,
        reason: 'con la vista completa congelada, el mínimo '
            'del dueño sigue en 0 como antes de la corrección');
  }, timeout: const Timeout(Duration(seconds: 120)));
}
