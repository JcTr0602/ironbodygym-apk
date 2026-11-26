/// 1.37 (H4-B1) — costura de UI de la anulación de
/// recogida en PendienteScreen (FFI real + servidor
/// falso que ACEPTA las ops, el arnés de
/// recogida_anulacion_test: con el servidor muerto de
/// recogida_137_ui, el motor acaba rechazando la op de
/// registro y borrando la fila local a mitad del flujo,
/// y la costura no puede ejercitarse entera).
/// - La tarjeta del entrenador lista sus recogidas en la
///   sección «Recogidas», cada una con «Anular recogida».
/// - El diálogo de confirmación dice el monto y el
///   entrenador.
/// - Al confirmar, la recogida queda marcada «Anulada»,
///   el botón desaparece y el «Recogido sin aplicar» se
///   va (la anulada ya no descuenta).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/bloque2_resto.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/ui/pendiente.dart';
import 'package:ironbody_gym/ui/recogida.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _tid = 111;
const _dueno = 735772141;

String _jwtFalso() {
  String b64(String s) => base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  return '${b64('{"alg":"HS256","typ":"JWT"}')}'
      '.${b64('{"exp":$exp,"sub":"uuid-dueno",'
      '"email":"jctr0602@ironbody.gym","aud":"authenticated"}')}'
      '.firma';
}

Future<HttpServer> _servidorFake() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({
          'access_token': _jwtFalso(),
          'token_type': 'bearer',
          'expires_in': 3600,
          'refresh_token': 'refresh-falso',
          'user': {
            'id': 'uuid-dueno',
            'email': 'jctr0602@ironbody.gym',
            'aud': 'authenticated',
            'app_metadata': {'telegram_id': 735772141},
            'user_metadata': {},
          },
        }));
      } else if (req.method == 'POST' &&
          path.endsWith('/rest/v1/sync_ops')) {
        res.statusCode = 201;
        res.write('[]');
      } else if (req.method == 'GET') {
        res.headers.contentType = ContentType.json;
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
class _RedirigirFake extends HttpOverrides {
  final int puerto;
  final String hostReal;
  _RedirigirFake(this.puerto, this.hostReal);
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    HttpOverrides.global = null;
    try {
      return _ClienteFake(HttpClient(context: context), puerto, hostReal);
    } finally {
      HttpOverrides.global = this;
    }
  }
}

class _ClienteFake implements HttpClient {
  final HttpClient _interno;
  final int _puerto;
  final String _hostReal;
  _ClienteFake(this._interno, this._puerto, this._hostReal);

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
          Future<bool> Function(Uri url, String scheme, String? realm)? f) =>
      _interno.authenticate = f;
  @override
  set authenticateProxy(
          Future<bool> Function(String host, int port, String scheme,
                  String? realm)?
              f) =>
      _interno.authenticateProxy = f;
  @override
  set badCertificateCallback(
          bool Function(X509Certificate cert, String host, int port)? f) =>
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

/// Espera a que el motor de sync quede inactivo: cada
/// ciclo emite su estado al terminar (push y pull), así
/// que 700 ms sin eventos = ningún ciclo vivo. Sin esto,
/// el ciclo en segundo plano que dispara
/// registrarEntregaEfectivo muere contra la BD cerrada
/// por un resetParaTest posterior (database_closed) y su
/// error async se atribuye al test en curso. (Patrón de
/// gestion128_m2a_dueno_test, que documentó la trampa.)
Future<void> _esperarSyncInactivo() async {
  final done = Completer<void>();
  Timer? t;
  late StreamSubscription<SyncStatus> sub;
  void armar() {
    t?.cancel();
    t = Timer(const Duration(milliseconds: 700), () {
      if (!done.isCompleted) done.complete();
    });
  }

  sub = SyncEngine.instance.statusStream.listen((_) => armar());
  armar();
  await done.future;
  await sub.cancel();
  t?.cancel();
}

/// Limpieza entre tests SIN resetParaTest: cerrar la BD
/// mataría el ciclo de sync en segundo plano del test
/// anterior. El servidor falso nunca confirma ops, así
/// que un ciclo tardío no puede borrar la cola que el
/// test siguiente va a leer (mismo razonamiento de
/// gestion128_m2a).
Future<void> _limpiar() async {
  final db = await LocalDb.instance.db;
  for (final t in [
    'pagos',
    'pagos_diarios',
    'ventas_suplementos',
    'servicio_ventas',
    'ops_queue',
    'gastos',
    'liquidaciones_caja',
    'entregas_efectivo',
    'espejo_entregas_efectivo',
  ]) {
    await db.delete(t);
  }
  await db.delete('meta', where: 'k = ?', whereArgs: ['usuarios_apk']);
}

Future<void> _sembrarPago({
  required int id,
  required double monto,
  required String fecha,
  int tid = _tid,
}) async {
  final db = await LocalDb.instance.db;
  await db.insert('pagos', {
    'id': id,
    'data': jsonEncode({
      'id': id,
      'monto': monto,
      'metodo': 'efectivo',
      'entregado': 0,
      'fecha': fecha,
      'telegram_user_id': tid,
    }),
    'sync_seq': id,
    'fecha': fecha,
    'cliente_id': 7,
    'telegram_user_id': tid,
    'metodo': 'efectivo',
  });
}

/// Simula que el servidor aplicó la entrega y el espejo
/// bajó con el pago marcado (el pull real).
Future<void> _marcarEntregado(int id) async {
  final db = await LocalDb.instance.db;
  final rows =
      await db.query('pagos', where: 'id = ?', whereArgs: [id]);
  final data =
      jsonDecode(rows.single['data'] as String) as Map<String, dynamic>;
  data['entregado'] = 1;
  await db.update('pagos', {'data': jsonEncode(data)},
      where: 'id = ?', whereArgs: [id]);
}

Future<Map<String, dynamic>> _payloadDeOp(String opUuid) async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('ops_queue',
      where: 'op_uuid = ?', whereArgs: [opUuid]);
  expect(rows, hasLength(1), reason: 'la op quedó encolada');
  expect(rows.single['tipo'], kTipoOpLiquidarEntrega);
  return jsonDecode(rows.single['payload'] as String)
      as Map<String, dynamic>;
}

Future<double> _listadoDelEntrenador(int tid) async {
  final (m, d, s, _) = await detallePendiente(tid);
  double t = 0;
  for (final x in m) {
    t += (x['monto'] as num?)?.toDouble() ?? 0;
  }
  for (final x in d) {
    t += (x['total'] as num?)?.toDouble() ?? 0;
  }
  for (final x in s) {
    t += ((x['precio_unitario'] as num?)?.toDouble() ?? 0) *
        ((x['cantidad'] as num?)?.toDouble() ?? 0);
  }
  return t;
}


Future<void> _pumpReal(WidgetTester tester, {int vueltas = 10}) async {
  await tester.runAsync(() async {
    for (var i = 0; i < vueltas; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 16));
    }
  });
}

Future<void> _esperarTexto(WidgetTester tester, String texto) async {
  for (var i = 0; i < 25 && find.text(texto).evaluate().isEmpty; i++) {
    await _pumpReal(tester, vueltas: 4);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    server = await _servidorFake();
    HttpOverrides.global = _RedirigirFake(
        server.port, Uri.parse(AppConfig.supabaseUrl).host);
    // E1-G3: el motor de sync habla SIEMPRE con la URL
        // real de AppConfig: sin redirección, el ciclo del
        // arranque pega contra el servidor real con el JWT
        // falso, tarda minutos vía proxy y _cargar nunca
        // aterriza (las secciones quedan en esqueleto). Se
        // redirige el host real a un puerto muerto: el ciclo
        // falla por transporte al instante, como sin
        // conexión, y la carga local aterriza.
        HttpOverrides.global = _RedirigirSupabase(9);
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      anonKey: 'dummy',
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'jctr0602@ironbody.gym',
      password: 'clave-de-mentira',
    );
    expect(AuthService().isOwner, isTrue);
    await LocalDb.resetParaTest();
  });

  tearDownAll(() async {
    await _esperarSyncInactivo();
    await server.close(force: true);
    HttpOverrides.global = null;
  });

  testWidgets(
      'la recogida se lista con su botón; el diálogo dice '
      'monto y entrenador; al confirmar queda «Anulada»',
      (tester) async {
    await tester.runAsync(() async {
      await _limpiar();
      final db = LocalDb.instance;
      await db.setMeta(
        'usuarios_apk',
        jsonEncode([
          {
            'telegram_id': 222222,
            'nombre': 'Gabriel',
            'username': 'gabriel'
          },
        ]),
      );
      // Un pago del entrenador (para que su tarjeta siga
      // viva tras la anulación) y la recogida anticipada
      // de 5000 que lo cubre y deja resto.
      await db.upsertMirror('pagos_diarios', 1, {
        'fecha': '2026-11-19',
        'total': 200,
        'metodo': 'efectivo',
        'registrado_por': 222222,
        'registrado_por_nombre': 'Gabriel',
      }, 9000);
      await registrarEntregaEfectivo(
        entrenadorTelegramId: 222222,
        montoEntregado: 5000,
        autorDuenoId: 735772141,
        permitirAnticipada: true,
      );
    });
    tester.view.physicalSize = const Size(824, 1830);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester
          .pumpWidget(const MaterialApp(home: PendienteScreen()));
    });
    await _pumpReal(tester, vueltas: 12);
    await _esperarTexto(tester, 'Gabriel');
    await tester.tap(find.text('Gabriel').first);
    await _pumpReal(tester, vueltas: 6);
    await _esperarTexto(tester, 'Recogidas');
    expect(find.text('Recogidas'), findsOneWidget);
    expect(find.text('Recogido sin aplicar'), findsOneWidget);
    expect(find.text('Anular recogida'), findsOneWidget);

    // El diálogo confirma con monto y entrenador.
    await tester.tap(find.text('Anular recogida'));
    await _pumpReal(tester, vueltas: 6);
    await _esperarTexto(tester, 'Entrenador: Gabriel');
    expect(find.text('Entrenador: Gabriel'), findsOneWidget);
    // E1-G3: las cifras se pintan con fmtMonto.
    expect(find.textContaining('Recogida: 5.000 CUP'),
        findsOneWidget);
    await tester.tap(
        find.widgetWithText(ElevatedButton, 'Anular recogida'));
    await _pumpReal(tester, vueltas: 12);

    // La pantalla recarga: la recogida queda «Anulada»,
    // sin botón, y el exceso desaparece. La recarga
    // completa de esta pantalla es lenta bajo contención
    // (segundos): el sondeo espera lo que haga falta. La
    // tarjeta conserva su estado desplegado; si el
    // arnés la reconstruyó plegada, se despliega.
    for (var i = 0;
        i < 60 && find.text('Anulada').evaluate().isEmpty;
        i++) {
      await _pumpReal(tester, vueltas: 5);
      if (i == 30) {
        await tester.tap(find.text('Gabriel').first);
      }
    }
    expect(find.text('Anulada'), findsOneWidget);
    expect(find.text('Anular recogida'), findsNothing);
    expect(find.text('Recogido sin aplicar'), findsNothing);

    // E1-G3: la anulación disparó el ciclo de sync (su
    // latido es un Timer.periodic que solo se cancela al
    // cerrar el ciclo): se espera a que la fase vuelva a
    // idle/error antes de terminar, como hace la fase del
    // candado de dis05_fase2 — si no, el invariante
    // «Timer is still pending» del arnés cae según la
    // carga de la tanda.
    // E1-G3: el drenaje ENTRELAZA espera real y avance
    // de la zona falsa — el ciclo mezcla red real (avanza
    // en runAsync) con temporizadores falsos de backoff
    // (avanzan con pump); esperar solo en real dejaba el
    // ciclo dormido en un backoff y su latido pendiente.
    for (var i = 0; i < 40; i++) {
      final fase = SyncEngine.instance.currentStatus.phase;
      if (fase == SyncPhase.idle || fase == SyncPhase.error) {
        break;
      }
      await tester.runAsync(() =>
          Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump(const Duration(seconds: 10));
    }
    // E1-G3: tras un push limpio la 1.39 (Fluidez E-2)
    // arma dos barridos diferidos (25 s y 65 s) cuyos
    // Timer quedan pendientes en la zona falsa; la
    // costura de test los cancela antes de cerrar.
    SyncEngine.instance.cancelarBarridosDiferidosParaTest();
    // E1-G3 (2ª pasada): el rebote del push contra el
    // lock arma el reintento externo (20 s × 3) DESPUÉS
    // de que la fase ya volvió a idle: se vacía esa
    // cadena con tiempo falso entrelazado y se vuelve
    // a cancelar barridos por si un reintento empujó.
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() =>
          Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump(const Duration(seconds: 10));
    }
    SyncEngine.instance.cancelarBarridosDiferidosParaTest();
    await tester.pump(const Duration(seconds: 1));
  });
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
  int _p(String h, int pt) => h == _hostReal ? _puerto : pt;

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
          Future<bool> Function(Uri url, String scheme, String? realm)? f) =>
      _interno.authenticate = f;
  @override
  set authenticateProxy(
          Future<bool> Function(
                  String host, int port, String scheme, String? realm)?
              f) =>
      _interno.authenticateProxy = f;
  @override
  set badCertificateCallback(
          bool Function(X509Certificate cert, String host, int port)? f) =>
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
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _interno.patchUrl(_u(url));
}
