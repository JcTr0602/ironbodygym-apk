/// Tests cazadores de Argón M5 que necesitan sesión de
/// entrenador (barrido de auto-cierre, cierre por id, cubreA):
/// el arnés de sesión falsa es el del panel 1.15 / M2-A,
/// copiado de gestion128_m3bc_test.dart (servidor local que
/// responde al sign-in con un JWT de entrenador y devuelve
/// vacío/201 a todo lo demás).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/cierre_automatico.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/turno_service.dart';
import 'package:flutter/material.dart';
import 'package:ironbody_gym/ui/cierre_turno.dart';
import 'package:ironbody_gym/ui/nomina.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _tid = 969869611; // Duany

// Arnés de sesión falsa (el del panel 1.15 / M2-A): un
// servidor local que responde al sign-in con un JWT de
// entrenador y devuelve vacío/201 a todo lo demás.
// ------------------------------------------------------------

String _jwtEntrenador() {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  return '${b64('{"alg":"HS256","typ":"JWT"}')}'
      '.${b64('{"exp":$exp,"sub":"uuid-entrenador",'
          '"email":"duany@ironbody.gym","aud":"authenticated"}')}'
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
          'access_token': _jwtEntrenador(),
          'token_type': 'bearer',
          'expires_in': 3600,
          'refresh_token': 'refresh-falso',
          'user': {
            'id': 'uuid-entrenador',
            'email': 'duany@ironbody.gym',
            'aud': 'authenticated',
            'app_metadata': {
              'telegram_id': '$_tid',
              'rol': 'entrenador',
            },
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

/// Espera a que el motor de sync quede inactivo (700 ms sin
/// eventos = ningún ciclo vivo), como en M2-A: evita que un
/// ciclo tardío muera contra la BD del test siguiente.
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

Future<bool> _esperarTexto(WidgetTester tester, String fragmento) async {
  // Sondeo intercalado: cada await de BD (ffi por isolate) en
  // la zona fake de testWidgets necesita un ciclo de
  // runAsync+pump para entregar, y las cadenas de carga de
  // estas pantallas encadenan decenas de lecturas. Con el
  // servidor falso confirmando las ops, el motor queda en
  // reposo y la carga avanza ciclo a ciclo (en producción,
  // zona real, es inmediata: la lentitud es del arnés).
  for (var i = 0; i < 90; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 100));
    if (find.textContaining(fragmento).evaluate().isNotEmpty) {
      return true;
    }
  }
  return false;
}

String _haceDias(int n) {
  final h = ahoraHabana();
  final d = DateTime.utc(h.year, h.month, h.day).subtract(Duration(days: n));
  return '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    server = await _servidorFake();
    HttpOverrides.global = _RedirigirFake(
        server.port, Uri.parse(AppConfig.supabaseUrl).host);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: AppConfig.supabaseUrl, anonKey: 'dummy');
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'duany@ironbody.gym',
      // El servidor falso acepta cualquier clave; se arma
      // por partes para que el literal no viaje entero.
      password: 'pw-' 'falsa',
    );
    expect(AuthService().telegramId, _tid);
    expect(AuthService().isOwner, isFalse);
  });

  tearDownAll(() async {
    await _esperarSyncInactivo();
    HttpOverrides.global = null;
    await server.close(force: true);
  });

  setUp(() async {
    await _esperarSyncInactivo();
    final db = await LocalDb.instance.db;
    await db.delete('turnos');
    await db.delete('ops_queue');
    await db.delete('meta',
        where: 'k LIKE ?', whereArgs: ['cierre_turno_%']);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('cache_horarios_gym');
  });

  group('M5-06 el barrido no cierra hoy ni cuenta duplicados', () {
    test(
        'turno de HOY queda abierto; el de ayer cierra, se '
        'cuenta una vez y su snapshot no fabrica hora ni '
        'desglose', () async {
      // Horarios de toda la semana: cierres a las 00:01/00:02
      // (cualquier hora de hoy ya pasó su límite + 30 min).
      final horarios = <Map<String, dynamic>>[
        for (var dia = 1; dia <= 7; dia++)
          {
            'dia_semana': dia,
            'abierto': true,
            'cierre_1': '00:01',
            'cierre_2': '00:02',
          },
      ];
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          'cache_horarios_gym', jsonEncode(horarios));
      final hoy = hoyHabanaIso();
      final ayer = _haceDias(1);
      await LocalDb.instance.insertarTurno(
        turnoId: 't-hoy',
        fechaTurno: hoy,
        turno: 'manana',
        horaApertura: '${hoy}T06:05:00-05:00',
        telegramId: _tid,
      );
      await LocalDb.instance.insertarTurno(
        turnoId: 't-ayer',
        fechaTurno: ayer,
        turno: 'tarde',
        horaApertura: '${ayer}T14:05:00-05:00',
        telegramId: _tid,
      );
      // La decisión pura SÍ cerraría el de hoy (su cierre_1
      // pasó hace horas): lo único que lo salva es la
      // exclusión fail-closed de fecha == hoy del barrido.
      expect(
        debeAutoCerrarTurno(
          fechaTurno: hoy,
          turno: 'manana',
          horarios: horarios,
          ahora: ahoraHabana(),
        ),
        isTrue,
        reason: 'sin la exclusión de hoy, el barrido lo '
            'cerraría: el cazador depende de esa guarda',
      );
      final r = await verificarCierresAutomaticos();
      expect(r.turnoIds, ['t-ayer']);
      final filaHoy = await LocalDb.instance.getTurno('t-hoy');
      expect('${filaHoy?['estado']}', startsWith('abierto'),
          reason: 'el turno de hoy NO se auto-cierra');
      final filaAyer = await LocalDb.instance.getTurno('t-ayer');
      expect('${filaAyer?['estado']}', startsWith('cerrado'));
      // Residual (c): sin hora_cierre fabricada y sin el
      // desglose de hoy en el snapshot de ayer.
      expect(filaAyer?['hora_cierre'], isNull);
      final snap = jsonDecode('${filaAyer?['cierre_snapshot']}')
          as Map<String, dynamic>;
      expect(snap['automatico'], isTrue);
      expect(snap['hora_cierre'], isNull);
      expect(snap['pendientes_count'], isNull);
      expect(snap['pendientes_cup'], isNull);
    });
  });

  group('M5-05 cerrar el turno sin resolver por su id', () {
    test(
        'sin turno de hoy, el de ayer se cierra por su id con '
        'el camino compartido (no un cierre vacío de hoy)',
        () async {
      final ayer = _haceDias(1);
      await LocalDb.instance.insertarTurno(
        turnoId: 't-sin-resolver',
        fechaTurno: ayer,
        turno: 'tarde',
        horaApertura: '${ayer}T14:05:00-05:00',
        telegramId: _tid,
      );
      expect(await TurnoService.instance.turnoActual(), isNull,
          reason: 'hoy no hay turno: el caso adjudicado');
      final sinResolver =
          await TurnoService.instance.turnosSinResolver();
      expect(sinResolver.map((t) => '${t['turno_id']}'),
          contains('t-sin-resolver'));
      final r = await ejecutarCierreTurnoPorId('t-sin-resolver',
          forzado: false);
      expect(r.ok, isTrue);
      final fila =
          await LocalDb.instance.getTurno('t-sin-resolver');
      expect('${fila?['estado']}', startsWith('cerrado'));
      // La op encolada es de ESE turno y de SU fecha: el
      // camino legado habría registrado un cierre de HOY sin
      // turno_id y el de ayer seguiría abierto.
      final ops = await LocalDb.instance.pendingOps();
      final cierres = ops
          .where((o) => '${o['tipo']}' == 'cierre_turno')
          .toList();
      expect(cierres, hasLength(1));
      final p = jsonDecode('${cierres.single['payload']}')
          as Map<String, dynamic>;
      expect(p['turno_id'], 't-sin-resolver');
      expect(p['fecha'], ayer);
    });
  });

  group('M5-11 remarcar suplencia sobre el turno abierto', () {
    test(
        'actualizarCubreA marca y desmarca SIN crear turnos '
        'nuevos', () async {
      final hoy = hoyHabanaIso();
      await LocalDb.instance.insertarTurno(
        turnoId: 't-cubre',
        fechaTurno: hoy,
        turno: 'manana',
        horaApertura: '${hoy}T06:05:00-05:00',
        telegramId: _tid,
      );
      await TurnoService.instance
          .actualizarCubreA('t-cubre', 'Gabriel');
      var fila = await LocalDb.instance.getTurno('t-cubre');
      expect(fila?['cubre_a'], 'Gabriel');
      // Quitar la marca: con abrirTurno era imposible
      // (ignora el null); aquí la columna queda limpia.
      await TurnoService.instance.actualizarCubreA('t-cubre', null);
      fila = await LocalDb.instance.getTurno('t-cubre');
      expect(fila?['cubre_a'], isNull);
      final d = await LocalDb.instance.db;
      final filas = await d.query('turnos');
      expect(filas, hasLength(1),
          reason: 'remarcar no abre la franja siguiente');
    });
  });

  group('M5-07 NominaScreen exige can_view_payroll', () {
    testWidgets(
        'un entrenador sin el permiso ve el candado, no la '
        'nómina de ambos', (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
            const MaterialApp(home: NominaScreen()));
        await Future<void>.delayed(
            const Duration(milliseconds: 300));
      });
      await tester.pump();
      // Sin la corrección, la pantalla componía la nómina
      // (esqueleto o contenido) sin enseñar jamás el candado.
      expect(find.text('No tienes permiso para ver la nómina.'),
          findsOneWidget);
    });
  });
}
