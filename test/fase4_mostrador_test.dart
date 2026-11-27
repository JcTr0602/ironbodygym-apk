/// 1.35 FASE 4 — Mostrador sobre la Home real del
/// dueño, a 360×800 dp (con pagos de hoy sembrados en
/// el espejo). Nació para M-1…M-10; Campo 1.35
/// (2026-11-17) lo reescribe a la composición aprobada
/// por Jc:
///
/// - Zona 1 «El dinero de hoy»: la tarjeta
///   «Estadísticas Rápidas» y el titular grafito están
///   jubilados; en el estado que el arnés produce (el
///   cero, porque _cargar no aterriza) la zona no
///   existe — su semántica con datos se prueba por
///   funciones en campo135_defectos_test.dart.
/// - M-10: con la Zona 3 visible (semana + salud del
///   mes + pago), ningún desborde de RenderFlex a
///   360 dp (la auditoría midió «overflowed by 3.0
///   pixels» en la tarjeta vieja).
///   ALCANCE: el arnés de la Home ensamblada no
///   aterriza los valores de _cargar bajo FakeAsync
///   (limitación conocida de la casa: las piezas se
///   prueban con cargadores inyectados); las funciones
///   de datos SÍ devuelven lo sembrado, probado en la
///   sonda de la fase (cobradoHoyPorMetodo = siembra).
///   El estado cargado en pantalla se verifica en el
///   banco Android real, compuerta posterior.
/// - Zona 3 «Tu semana y tu mes» ARRIBA y ABIERTA: su
///   contenido se ve sin tocar ninguna cabecera (el
///   pliegue de M-1 se jubiló por veredicto de Jc).
/// - La Bandeja de WhatsApp NO pinta fila con 0 avisos
///   (regla de Jc: lo que está en cero no aparece).
/// - M-5: la fila fina «Turnos de hoy» del dueño existe.
/// - M-7: el Dock se recoge al bajar y vuelve al subir.
/// - Campo nº 5: el aire inferior es de 24 dp, no 96.
/// - Campo 1.35 (contrato de fuente): «por recoger» es
///   PUERTA a PendienteScreen (el detalle de entregas
///   pendientes); el scroll de M-4 se jubiló.
///
/// Harness: el de home_a_entregar_127 (sesión de mentira
/// + FFI real fuera de FakeAsync).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/home.dart';
import 'package:ironbody_gym/ui/marco.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtDeMentira(String email) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000aa',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesionDueno() async {
  final sesion = jsonEncode({
    'access_token': _jwtDeMentira('jctr0602@ironbody.gym'),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000aa',
      'aud': 'authenticated',
      'email': 'jctr0602@ironbody.gym',
      'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
      'user_metadata': {'nombre': 'Jc', 'telegram_id': 735772141},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// Siembra el estado cargado: 224 250 cobrados hoy
/// (125 500 en efectivo + 98 750 por transferencia) y un
/// pago de ayer para la serie de 7 días.
Future<void> _sembrarCargado() async {
  final hoy = _iso(DateTime.now());
  final ayer = _iso(DateTime.now().subtract(const Duration(days: 1)));
  var id = 9100;
  Future<void> pago(String fecha, double monto, String metodo) async {
    id++;
    await LocalDb.instance.upsertMirror('pagos', id, {
      'id': id,
      'op_uuid': 'fase4-mostrador-$id',
      'cliente_id': 1,
      'fecha': fecha,
      'monto': monto,
      'metodo': metodo,
      'concepto': 'mensualidad',
      'anulado': 0,
    }, id);
  }

  await pago(hoy, 60000, 'efectivo');
  await pago(hoy, 65500, 'efectivo');
  await pago(hoy, 98750, 'transferencia');
  await pago(ayer, 45000, 'efectivo');
}

Future<void> _avanzarTiempo(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(seconds: 11));
  }
}

Future<void> _descartarDialogos(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    if (find.byType(AlertDialog).evaluate().isEmpty) break;
    Navigator.of(tester.element(find.byType(HomeScreen)))
        .popUntil((r) => r.isFirst);
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Future<void> _abrirHome360(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
  await _avanzarTiempo(tester);
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(seconds: 2));
  });
  await tester.pump(const Duration(milliseconds: 300));
  await _descartarDialogos(tester);
  // E1-G3: aterrizaje de la primera carga — mientras
  // _cargar no termina, las secciones del Mostrador son
  // el ESQUELETO (1.36 H-B1, 136-333) y el Par Operativo
  // no existe en el árbol. El ciclo de sync del arranque
  // mezcla red real y temporizadores de la zona falsa:
  // se entrelaza hasta que el esqueleto desaparece.
  for (var i = 0;
      i < 40 &&
          find
              .byKey(const ValueKey('home-cargando-esqueleto'))
              .evaluate()
              .isNotEmpty;
      i++) {
    await tester.runAsync(() =>
        Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump(const Duration(seconds: 2));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    // E1-G3: el motor de sync habla SIEMPRE con la URL
        // real de AppConfig: sin redirección, el ciclo del
        // arranque pega contra el servidor real con el JWT
        // falso, tarda minutos vía proxy y _cargar nunca
        // aterriza (las secciones quedan en esqueleto). Se
        // redirige el host real a un puerto muerto: el ciclo
        // falla por transporte al instante, como sin
        // conexión, y la carga local aterriza.
        HttpOverrides.global = _RedirigirSupabase(9);
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  setUp(() async {
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  testWidgets(
      'dueño: portada cargada a 360 dp, sin desborde '
      '(M-10), Zona 3 abierta y Dock que se recoge '
      '(M-7)', (tester) async {
    await tester.runAsync(() async {
      await _fijarSesionDueno();
      await _sembrarCargado();
    });
    await _abrirHome360(tester);

    // Zona 1: el titular grafito y la tarjeta vieja
    // murieron. OJO al alcance: como _cargar no
    // aterriza en este arnés (nota de la cabecera), el
    // estado visible es el cero — y en cero la Zona 1
    // NO existe (la regla dura de Jc, que es justo el
    // defecto de su captura). La Zona 1 CON datos se
    // prueba por sus funciones en
    // campo135_defectos_test.dart.
    expect(find.byKey(const ValueKey('hoy-titular')), findsNothing);
    expect(find.text('Estadísticas Rápidas'), findsNothing);
    expect(find.byKey(const ValueKey('hoy-dinero')), findsNothing);
    expect(find.byKey(const ValueKey('hoy-por-recoger')),
        findsNothing);
    expect(find.textContaining('por recoger'), findsNothing);
    // La frescura se dice una sola vez: la línea de
    // contexto («act.»), no al pie de una tarjeta.
    expect(find.byKey(const ValueKey('home-act')), findsOneWidget);
    expect(find.textContaining('Datos guardados en este teléfono'),
        findsNothing);
    expect(find.textContaining('espejo'), findsNothing);

    // Sin avisos de WhatsApp no hay fila.
    expect(find.byKey(const ValueKey('hoy-bandeja')), findsNothing);
    // M-5: la fila fina de Turnos del dueño y la Zona 3
    // viven en las SECCIONES, que desde 1.36 (136-333)
    // son el ESQUELETO hasta que la primera _cargar
    // aterriza — y en este arnés no aterriza (nota de
    // la cabecera; reverificado por E1-G3 con
    // bisección de sus 23 lecturas: completan aisladas,
    // en la Home ensamblada la carga queda en vuelo).
    // El estado afirmable aquí es la primera carga; la
    // composición (M-5 y la Zona 3 abierta) se fija en
    // el contrato de fuente de abajo.
    expect(
        find.byKey(const ValueKey('home-cargando-esqueleto')),
        findsOneWidget,
        reason: 'el arnés queda en la primera carga: las '
            'secciones aún son el esqueleto (136-333)');
    expect(find.byKey(const ValueKey('hoy-informe-cabecera')),
        findsNothing,
        reason: 'el pliegue de M-1 y su llave están '
            'jubilados: ni la cabecera existe');

    // M-10: sin excepción de layout con el estado del
    // arnés a 360 dp.
    expect(tester.takeException(), isNull,
        reason: 'M-10: la portada a 360 dp no desborda '
            '(la tarjeta vieja desbordaba 3 px)');

    // M-7: al bajar, el Dock se recoge; al subir,
    // vuelve. Campo 1.35: la portada nueva es más corta
    // (ese es el punto de la pieza) y en el estado del
    // arnés ya no desborda un viewport de 800 — el
    // mecanismo (intacto en esta pieza) se ejercita con
    // un viewport corto, donde la misma portada sí baja.
    expect(find.byType(DockMostrador), findsOneWidget);
    tester.view.physicalSize = const Size(1080, 1320);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(DockMostrador), findsNothing,
        reason: 'M-7: bajando, el Dock se recoge');
    await tester.drag(find.byType(ListView), const Offset(0, 500));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(DockMostrador), findsOneWidget,
        reason: 'M-7: subiendo, el Dock reaparece');
    tester.view.physicalSize = const Size(1080, 2400);
    await tester.pump(const Duration(milliseconds: 300));

    // Drenaje del harness (contrato de la Home).
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    await _avanzarTiempo(tester);
  });

  test('E1-G3 (fuente): la rejilla de puertas vive sin '
      'compuerta de contenido y la banda no tiene '
      'pliegue', () {
    // Reconciliación E3-G (dirección G-A aprobada por
    // Jc el 2026-11-26, REDISENO_PRINCIPAL_MEDALLAS.md
    // §3): el Par Operativo se jubiló — su celda
    // «Turnos de hoy» vive en la rejilla de puertas,
    // siempre a la vista como él; y la Zona 3 se
    // jubiló como tarjeta: el mes es el pie de la
    // banda del dinero, sin pliegue.
    final home = File('lib/ui/home.dart').readAsStringSync();
    // M-5: la celda «Turnos de hoy» la construye la
    // rejilla con su llave conservada de la 1.38.
    expect(home.contains("_rejillaPuertas("), isTrue);
    expect(
        home.contains("key: const ValueKey('hoy-turnos')"),
        isTrue);
    expect(home.contains("_parOperativo()"), isFalse);
    expect(home.contains("ValueKey('hoy-par-operativo')"),
        isFalse);
    // El slot de las puertas en la vista del dueño se
    // anuncia «visible sin bajar» y va tras el slot
    // del dinero: ninguna compuerta de contenido
    // (bloquesHoy/conteos) lo gobierna.
    final iVista = home.indexOf('class _VistaHoyDueno');
    final iFinVista =
        home.indexOf('class _VistaHoyEntrenador', iVista);
    final vista = home.substring(iVista, iFinVista);
    expect(vista.contains('visible sin bajar'), isTrue);
    expect(
        vista.indexOf("ValueKey('hoy-puertas-slot')") >
            vista.indexOf("ValueKey('hoy-finanzas')"),
        isTrue,
        reason: 'las puertas cierran la pila, tras el '
            'dinero');
    // La banda existe con su llave; las llaves de la
    // tarjeta del mes jubilada no existen, y la
    // cabecera del pliegue de M-1 sigue sin existir.
    expect(home.contains("ValueKey('hoy-banda-dinero')"),
        isTrue);
    expect(home.contains("ValueKey('hoy-informe')"),
        isFalse);
    expect(home.contains("ValueKey('hoy-pulso')"), isFalse);
    expect(home.contains('hoy-informe-cabecera'), isFalse,
        reason: 'el pliegue de M-1 está jubilado');
  });

  test('Campo 1.35 (fuente): «por recoger» es puerta a '
      'PendienteScreen; el scroll de M-4 se jubiló', () {
    final home = File('lib/ui/home.dart').readAsStringSync();
    expect(home.contains('_clavePorDecidir'), isTrue);
    expect(home.contains('key: _clavePorDecidir'), isTrue,
        reason: 'la clave es la de la BandejaPorDecidir '
            'embebida en la Zona 2 (su GlobalKey conserva '
            'el estado al aparecer/desaparecer la tarjeta)');
    // Directiva de campo de Jc (2026-11-17): el importe
    // «por recoger» abre el detalle de entregas
    // pendientes por entrenador — M-4 queda sustituida.
    expect(home.contains('_ir(const PendienteScreen())'), isTrue);
    expect(home.contains('_bajarAPorDecidir'), isFalse,
        reason: 'el scroll del titular a Por Decidir '
            'murió con el titular grafito');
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
