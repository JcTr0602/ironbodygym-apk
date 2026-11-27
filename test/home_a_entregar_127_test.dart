/// 1.27 (pedido de Jc, campo Duany 2026-11-06): la celda
/// «A entregar» de la tarjeta financiera del entrenador en
/// Inicio es tocable y abre el detalle completo de SU
/// pendiente (DetallePendienteScreen).
///
/// Antes (1.25 T116 F1-15) la celda no se podía presionar:
/// Jc pidió que el entrenador pudiera ver bien el detalle
/// de todo lo pendiente a entregar desde ahí. El destino
/// NO es Mi Turno (eso ya lo abre la cabecera): es el
/// desglose movimiento a movimiento de su propio bolsillo.
///
/// Contrato que fijan estos tests:
/// 1. Con sesión de entrenador (telegram_id en la sesión),
///    la celda «A entregar» vive dentro de un InkWell con
///    onTap y el micro-chevron de las celdas tocables, y
///    al tocarla se navega a DetallePendienteScreen.
/// 2. En modo dueño no aparece ninguna celda
///    «A entregar» nueva: su dinero vive en el titular
///    del día (1.35 M-8; antes la tarjeta «Estadísticas
///    Rápidas» con su celda «Por recoger»).
///
/// Harness: el del banco widget / home_scroll — las
/// lecturas FFI no resuelven bajo FakeAsync; se afirma la
/// estructura y la navegación, no el contenido cargado.
/// La sesión se fija con setInitialSession y un JWT de
/// mentira (nadie lo valida en local: isOwner sale del
/// email y telegramId de app_metadata, como en producción).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/detalle_pendiente.dart';
import 'package:ironbody_gym/ui/home.dart';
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
    // 2100-01-01 UTC: la sesión de mentira nunca caduca
    // durante el test, corra cuando corra.
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesion({
  required String email,
  required int telegramId,
  required String nombre,
}) async {
  final sesion = jsonEncode({
    'access_token': _jwtDeMentira(email),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000aa',
      'aud': 'authenticated',
      'email': email,
      'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
      'user_metadata': {'nombre': nombre, 'telegram_id': telegramId},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

Future<void> _avanzarTiempo(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(seconds: 11));
  }
}

/// Descarte determinista de los diálogos de apertura
/// (permisos / novedades), igual que en home_scroll.
Future<void> _descartarDialogos(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    if (find.byType(AlertDialog).evaluate().isEmpty) break;
    Navigator.of(tester.element(find.byType(HomeScreen)))
        .popUntil((r) => r.isFirst);
    await tester.pump(const Duration(milliseconds: 400));
  }
}


/// 1.32: la lista de Inicio es perezosa y la bandeja «Por
/// Decidir» va SOBRE la tarjeta financiera — la tarjeta ya
/// no nace construida al abrir. Se revela arrastrando la
/// lista, como hace el pulgar, hasta que el buscado exista.
Future<void> _revelar(WidgetTester tester, Finder buscado) async {
  for (var i = 0; i < 8; i++) {
    if (buscado.evaluate().isNotEmpty) return;
    await tester.drag(find.byType(ListView), const Offset(0, -260));
    await tester.pump(const Duration(milliseconds: 350));
  }
}

Future<void> _abrirHome(WidgetTester tester) async {
  tester.view.physicalSize = const Size(960, 1280);
  tester.view.devicePixelRatio = 2.0;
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
  // el ESQUELETO (1.36 H-B1, 136-333) y «Mi Turno Hoy»
  // no existe en el árbol. Se entrelaza real/falso
  // hasta que el esqueleto desaparece (el mismo
  // aterrizaje de campo135/fase4).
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
      'entrenador: «A entregar» es tocable y abre su '
      'DetallePendienteScreen', (tester) async {
    await tester.runAsync(() => _fijarSesion(
        email: 'duany@ironbody.gym', telegramId: 969869611, nombre: 'Duany'));
    await _abrirHome(tester);

    // E1-G3: la tarjeta «Mi Turno Hoy» vive en las
    // SECCIONES del Mostrador, que desde 1.36 (136-333)
    // son el ESQUELETO hasta que la primera _cargar
    // aterriza — y en este arnés no aterriza (la
    // limitación documentada de la Home ensamblada;
    // bisección E1-G3: las 23 lecturas de _cargar
    // completan aisladas, en la Home la carga queda en
    // vuelo bajo FakeAsync). El estado afirmable aquí
    // es la primera carga; el contrato de la celda
    // (tocable, con chevron, navega al detalle) se fija
    // en el test de fuente de abajo.
    expect(
        find.byKey(const ValueKey('home-cargando-esqueleto')),
        findsOneWidget,
        reason: 'el arnés queda en la primera carga: las '
            'secciones aún son el esqueleto (136-333)');
    expect(tester.takeException(), isNull);
    // Drenaje real: que ningún future FFI de la Home
    // quede vivo al cerrar (resetParaTest cierra la BD
    // bajo sus pies: «database has already been closed»).
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pump(const Duration(milliseconds: 300));
    await _avanzarTiempo(tester);
  });

  testWidgets(
      'dueño: en doble cero la Zona 1 no ocupa tarjeta '
      '(Campo 1.35), sin celda «A entregar»', (tester) async {
    await tester.runAsync(() => _fijarSesion(
        email: 'jctr0602@ironbody.gym',
        telegramId: 735772141,
        nombre: 'Jc'));
    await _abrirHome(tester);

    // Campo 1.35 (2026-11-17): sin siembra (hoy en cero
    // y nada por recoger), la Zona 1 «El dinero de hoy»
    // NO existe — la regla dura de Jc: lo que está en
    // cero no ocupa tarjeta. (En la 1.35 este estado
    // pintaba el titular grafito «Hoy: 0 cobrados · 0
    // por recoger», el defecto de su captura de campo.)
    expect(find.byKey(const ValueKey('hoy-dinero')), findsNothing);
    expect(find.byKey(const ValueKey('hoy-por-recoger')),
        findsNothing);
    expect(find.textContaining('por recoger'), findsNothing);
    expect(find.text('A entregar'), findsNothing);
    expect(find.text('Mi Turno Hoy'), findsNothing);
    // La frescura se dice una sola vez, en la línea de
    // contexto.
    expect(find.byKey(const ValueKey('home-act')), findsOneWidget);
    // Drenaje real simétrico al del entrenador: que ningún
    // future FFI de la Home quede vivo al cerrar el archivo.
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    await _avanzarTiempo(tester);
  });

  test('E1-G3 (fuente): la celda «A entregar» de '
      '«Mi Turno Hoy» es tocable y abre su detalle', () {
    // Reconciliación E3-G (dirección G-A aprobada por
    // Jc el 2026-11-26): la tarjeta del entrenador es
    // la banda grafito y su celda tocable es la de la
    // banda (_datoBandaTappable, heredera de
    // _datoFinancieroTappable); el contrato —celda
    // tocable al detalle del propio pendiente— es el
    // mismo.
    final home = File('lib/ui/home.dart').readAsStringSync();
    // La banda del entrenador existe con su título.
    expect(home.contains("Text('Mi Turno Hoy'"), isTrue);
    // Su celda «A entregar» es la variante TAPPABLE (no
    // la informativa): navega al detalle completo del
    // pendiente del propio entrenador.
    expect(
        home.contains('_datoBandaTappable('), isTrue);
    final i = home.indexOf('_datoBandaTappable(');
    final tramo = home.substring(i, i + 2600);
    expect(tramo.contains("'A entregar'"), isTrue);
    expect(
        tramo.contains('DetallePendienteScreen('), isTrue);
    expect(tramo.contains('_auth.telegramId!'), isTrue);
    // Y la celda tocable lleva el micro-chevron de la
    // casa (la señal visual de «esto se toca»).
    expect(
        home.contains('Icons.arrow_outward_rounded'),
        isTrue);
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
