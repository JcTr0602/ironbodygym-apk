/// 1.51 (HÉROE, observación 1 del banco de la 1.50,
/// CONFIRMADA en gestion_151/ADJUDICACION_BANCO.md): el
/// héroe de Sincronización adoptaba el error de la última
/// corrida del Diario comparándola SOLO contra el sello
/// last_sync_ok. Como las corridas automáticas completas
/// 0/0 se BORRAN del Diario (corridaSinPlaza), una
/// automática fallida quedaba como «última corrida»
/// perpetua y ninguna recuperación posterior la enterraba:
/// héroe rojo («Falló la última sincronización — No hay
/// conexión a internet») contra la banda en verde.
///
/// Cura: la fuente Diario de detalle() solo manda si NO
/// existe un cierre completo posterior a la corrida
/// fallida — contando las completas guardadas Y los
/// chequeos vacíos borrados, cuyo rastro es el sello
/// `ultimo_chequeo_vacio_ts` — y run() avanza el sello en
/// el residuo sin error de transporte (bajada incompleta
/// sin excepciones: «sin verificar»).
///
/// SYNC-04 queda intacto: un fallo posterior al último OK
/// SIN cierre completo posterior SIGUE pintándose.
///
/// Discriminante: HERO-01 y HERO-03 son ROJOS contra la
/// base 47cd818a (el error del Diario sobrevive a los
/// cierres completos posteriores) y VERDES con la cura;
/// HERO-02 es el caso contrario y pasa en ambas.
/// HERO-04 fija el complemento del sello.
///
/// Arnés: el servidor falso de fase1_correcciones_sync
/// (HttpOverrides sobre el host real); ninguna petición
/// sale de la máquina.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/diario_sync.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

bool filaMalaClientes = false;

String _jwtConExp(int exp) {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  return '${b64('{"alg":"HS256","typ":"JWT"}')}'
      '.${b64('{"exp":$exp,"sub":"uuid-dueno",'
          '"email":"jctr0602@ironbody.gym","aud":"authenticated"}')}'
      '.firma';
}

Map<String, dynamic> _respuestaAuth() {
  final exp =
      (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  return {
    'access_token': _jwtConExp(exp),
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
}

Future<HttpServer> _servidorFake() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(_respuestaAuth()));
      } else if (req.method == 'GET' &&
          path.endsWith('/rest/v1/sync_estado')) {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode([
          {
            'id': 1,
            'server_seq': 500,
            'ajustes': <String, dynamic>{},
            'usuarios': [],
            'actividad': [],
          }
        ]));
      } else if (req.method == 'GET') {
        res.headers.contentType = ContentType.json;
        if (filaMalaClientes &&
            path.endsWith('/rest/v1/sync_clientes')) {
          // Una fila cuyo payload no se puede aplicar: la
          // pasada la cuenta como fallida y deja el atasco
          // «sin verificar» persistido (residuo, no
          // transporte: el servidor respondió).
          res.statusCode = 200;
          res.write(jsonEncode([
            {'id': 999001, 'sync_seq': 600, 'data': '<<json-roto'}
          ]));
        } else {
          res.write('[]');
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
      await File(p.join(dir, 'test_g151_heroe.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

/// El error crudo que una pull periódica sin red deja en
/// el Diario (la excepción escapa por el finally del
/// candado y cierra la corrida como fallida).
const _crudoSinRed = 'SocketException: Failed host lookup: '
    '$_hostReal (OS Error: No address associated with '
    'hostname, errno = 7)';

/// Epoch base de los escenarios (segundos): los tiempos se
/// fijan a mano para que el orden sea exacto.
const _t0 = 1765000000;

Future<void> _corridaFallidaSinRed(int inicio, int fin) async {
  final id = await DiarioSync.instance.abrirCorrida(
      tipo: 'completa',
      origen: OrigenCorrida.automatica,
      ahoraEpoch: inicio);
  await DiarioSync.instance.cerrarCorrida(id,
      estado: EstadoCorrida.fallida,
      duracionMs: 10,
      errorDetalle: _crudoSinRed,
      ahoraEpoch: fin);
}

/// Un chequeo automático completo sin cambios: cerrarCorrida
/// lo BORRA del Diario (sin plaza) y solo deja el sello
/// `ultimo_chequeo_vacio_ts` en meta.
Future<void> _chequeoVacioCompleto(int inicio, int fin) async {
  final id = await DiarioSync.instance.abrirCorrida(
      tipo: 'completa',
      origen: OrigenCorrida.automatica,
      ahoraEpoch: inicio);
  final quedo = await DiarioSync.instance.cerrarCorrida(id,
      estado: EstadoCorrida.completa,
      duracionMs: 5,
      ahoraEpoch: fin);
  expect(quedo, isFalse,
      reason: 'control: el chequeo vacío no gana plaza '
          'en el Diario (se borra)');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = 'test_g151_heroe.db';
    server = await _servidorFake();
    HttpOverrides.global = _RedirigirSupabase(server.port);
    await Supabase.initialize(
        url: AppConfig.supabaseUrl, publishableKey: 'dummy');
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'jctr0602@ironbody.gym',
      password: 'clave-falsa-del-arnes',
    );
    expect(AuthService().loggedIn, isTrue);
  });

  setUp(() async {
    filaMalaClientes = false;
    await _bdVacia();
  });

  tearDownAll(() async {
    await server.close(force: true);
  });

  test('HERO-01 · escenario del banco: fallo de red en '
      'automática + dos chequeos completos vacíos → el '
      'héroe se limpia y coincide con la banda', () async {
    await _corridaFallidaSinRed(_t0, _t0 + 10);
    // Control: sin recuperación posterior, el héroe pinta
    // el fallo (la firma del banco: texto de describirError
    // para sin_conexion, sin marco de pierna ni «· HH:MM»).
    final antes = await SyncEngine.instance.detalle();
    expect(antes.error, isNotNull);
    expect(antes.error, contains('No hay conexión a internet'),
        reason: 'control: el fallo del Diario manda antes '
            'de cualquier recuperación');
    // Dos ciclos «Todo estaba al día» (automáticos,
    // completos, 0/0): se borran del Diario…
    await _chequeoVacioCompleto(_t0 + 120, _t0 + 125);
    await _chequeoVacioCompleto(_t0 + 240, _t0 + 245);
    // …y la fallida SIGUE siendo la última corrida guardada
    // (el rastro forense no se toca)…
    final ultima = await DiarioSync.instance.ultimaCorrida();
    expect(ultima, isNotNull);
    expect(ultima!.estado, EstadoCorrida.fallida,
        reason: 'control: la fallida conserva su plaza '
            'forense en el Diario');
    // …pero el héroe ya no la adopta: hubo cierres
    // completos posteriores que demuestran recuperación.
    final det = await SyncEngine.instance.detalle();
    expect(det.error, isNull,
        reason: 'una corrida completa posterior entierra '
            'el error del Diario para el héroe');
  });

  test('HERO-02 · SYNC-04 intacto: fallo posterior al '
      'último OK SIN cierre completo posterior → el héroe '
      'SIGUE mostrando el fallo', () async {
    await _corridaFallidaSinRed(_t0, _t0 + 10);
    final det = await SyncEngine.instance.detalle();
    expect(det.error, isNotNull,
        reason: 'sin recuperación posterior demostrada, '
            'el diseño SYNC-04 manda: el fallo se pinta');
    expect(det.error, contains('No hay conexión a internet'));
    expect(det.error, isNot(contains('SocketException')),
        reason: 'y sigue sin filtrar el crudo forense');
  });

  test('HERO-03 · una completa GUARDADA que cierra después '
      'de la fallida (aunque abrió antes) también la '
      'entierra', () async {
    // La completa abre primero pero cierra la última:
    // ultimaCorrida() ordena por inicio y devuelve la
    // fallida; el cierre completo es, sin embargo,
    // posterior a su fin.
    final idCompleta = await DiarioSync.instance.abrirCorrida(
        tipo: 'completa',
        origen: OrigenCorrida.manual,
        ahoraEpoch: _t0);
    await _corridaFallidaSinRed(_t0 + 5, _t0 + 10);
    await DiarioSync.instance.cerrarCorrida(idCompleta,
        estado: EstadoCorrida.completa,
        duracionMs: 30,
        subidos: 1,
        ahoraEpoch: _t0 + 30);
    final ultima = await DiarioSync.instance.ultimaCorrida();
    expect(ultima!.estado, EstadoCorrida.fallida,
        reason: 'control: la fallida es la última por '
            'inicio — el escenario que la base no enterraba');
    final det = await SyncEngine.instance.detalle();
    expect(det.error, isNull,
        reason: 'el cierre completo posterior (fin mayor) '
            'entierra el error del Diario');
  });

  test('HERO-04 · run() con residuo «sin verificar» (sin '
      'error de transporte) avanza el sello y NO limpia el '
      'error persistido', () async {
    filaMalaClientes = true;
    final res = await SyncEngine.instance.run(forzar: true);
    final db = LocalDb.instance;
    expect(res.error, isNotNull,
        reason: 'control: el ciclo cerró con error '
            'visible (residuo de bajada)');
    expect(await db.getMeta('last_sync_error'),
        'bajada_incompleta',
        reason: 'control: el residuo persiste su código '
            'en el registro único');
    expect(await db.getMeta('last_sync_ok'), isNotNull,
        reason: 'sin error de transporte (el servidor '
            'respondió; el residuo es de aplicación), el '
            'sello avanza: «Última sincronización» no se '
            'queda en el día anterior');
  });
}
