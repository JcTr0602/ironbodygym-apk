/// 1.37 (H4) — batería de la recogida anticipada y de las
/// piezas nuevas del carril, contra la capa de datos real
/// (FFI + sesión de dueño de mentira, arnés de
/// liquidacion_panel115 / lote135_sl5b).
///
/// Qué fija, por los invariantes del diseño (AUDITORIA_PREVIA):
/// - E1: recogida con pendiente CERO o inexistente: se
///   registra entera como resto, op con marca anticipada e
///   ids vacíos (el caso central de Jc: recoge el dinero
///   antes de que el entrenador suba su primer pago).
/// - E2: los pagos que llegan DESPUÉS descuentan lo
///   recogido solos; el exceso «sin aplicar» baja hasta 0
///   cuando los pagos cubren, y el neto crece limpio con lo
///   que sobra.
/// - E3: el marcado es FIFO por fecha entre fuentes
///   mezcladas (diario viejo antes que mensual nuevo).
/// - E4: recoger el resto después NO cuenta dos veces:
///   entre las dos recogidas se marca cada pago una sola
///   vez y el pendiente final es 0.
/// - E6: CAMPO-15 intacto por la vía anticipada.
/// - E7: sin marca anticipada, el exceso se sigue
///   rechazando (la validación de siempre no se debilita).
/// - Puras: el filtro del roster y la fórmula del exceso.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/bloque2_resto.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/sync.dart';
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
            'app_metadata': {},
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
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      anonKey: 'dummy',
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'jctr0602@ironbody.gym',
      password: 'x',
    );
    expect(AuthService().isOwner, isTrue);
    // El ÚNICO reset del archivo: a partir de aquí la BD
    // queda abierta para todos los tests (ver _limpiar).
    await LocalDb.resetParaTest();
  });

  tearDownAll(() async {
    await _esperarSyncInactivo();
    await server.close(force: true);
    HttpOverrides.global = null;
  });

  setUp(() async {
    await _limpiar();
  });

  tearDown(() async {
    await _esperarSyncInactivo();
  });

  test('E1 · recogida con pendiente cero: resto entero, op anticipada',
      () async {
    // Sin NINGÚN pago del entrenador en el teléfono.
    expect(await pendienteDeltaC1(_tid), 0);
    final uuid = await registrarEntregaEfectivo(
      entrenadorTelegramId: _tid,
      montoEntregado: 5000,
      autorDuenoId: _dueno,
      permitirAnticipada: true,
    );
    final db = await LocalDb.instance.db;
    final libro = await db.query('entregas_efectivo');
    expect(libro, hasLength(1));
    expect(libro.single['monto_entregado'], 5000);
    expect(libro.single['resto_sin_ids'], 5000);
    final payload = await _payloadDeOp(uuid);
    expect(payload['anticipada'], isTrue);
    expect(payload['resto_sin_ids'], 5000);
    final opIds = payload['op_ids'] as Map<String, dynamic>;
    for (final lista in opIds.values) {
      expect(lista as List, isEmpty);
    }
    // El entrenador queda localizable por su libro aunque
    // no tenga pagos (la tarjeta sintética de la vista).
    expect(await entrenadoresConEntregasC1(), contains(_tid));
    // Y su pendiente sigue en 0 (piso), no en negativo.
    expect(await pendienteEntrega(_tid), 0);
  });

  test(
      'E2 · los pagos que llegan después descuentan solos; '
      'el exceso baja a cero al cubrir', () async {
    await registrarEntregaEfectivo(
      entrenadorTelegramId: _tid,
      montoEntregado: 5000,
      autorDuenoId: _dueno,
      permitirAnticipada: true,
    );
    // Llega un pago de 3000: neto 0 y exceso visible 2000.
    await _sembrarPago(id: 1, monto: 3000, fecha: '2026-11-19');
    expect(await pendienteEntrega(_tid), 0);
    var exceso = excesoRecogidoSinAplicar(
      contribucionLibro: await contribucionLibroC1(_tid),
      listadoCup: await _listadoDelEntrenador(_tid),
      arrastreCup: 0,
    );
    expect(exceso, 2000);
    // Llegan 2000 más: la recogida queda cubierta entera.
    await _sembrarPago(id: 2, monto: 2000, fecha: '2026-11-19');
    expect(await pendienteEntrega(_tid), 0);
    exceso = excesoRecogidoSinAplicar(
      contribucionLibro: await contribucionLibroC1(_tid),
      listadoCup: await _listadoDelEntrenador(_tid),
      arrastreCup: 0,
    );
    expect(exceso, 0);
    // Y lo que pase de la recogida es pendiente limpio.
    await _sembrarPago(id: 3, monto: 4000, fecha: '2026-11-19');
    expect(await pendienteEntrega(_tid), 4000);
  });

  test('E3 · FIFO por fecha entre fuentes mezcladas', () async {
    // Diario del 5 (500), mensual del 10 (2000), mensual
    // del 12 (2000). Recogida de 2500: marca el diario y
    // el mensual del 10, enteros; el del 12 no entra.
    await LocalDb.instance.upsertMirror('pagos_diarios', 5, {
      'fecha': '2026-11-05',
      'total': 500,
      'metodo': 'efectivo',
      'registrado_por': _tid,
      'registrado_por_nombre': 'Entrenador',
    }, 9001);
    await _sembrarPago(id: 10, monto: 2000, fecha: '2026-11-10');
    await _sembrarPago(id: 11, monto: 2000, fecha: '2026-11-12');
    final uuid = await registrarEntregaEfectivo(
      entrenadorTelegramId: _tid,
      montoEntregado: 2500,
      autorDuenoId: _dueno,
    );
    final payload = await _payloadDeOp(uuid);
    final opIds = payload['op_ids'] as Map<String, dynamic>;
    expect(opIds['pagos_diarios'], [5]);
    expect(opIds['pagos'], [10]);
    expect(payload['resto_sin_ids'], 0);
    expect(payload.containsKey('anticipada'), isFalse,
        reason: 'sin sobregiro no hay marca anticipada');
  });

  test(
      'E4 · recoger el resto después no cuenta dos veces',
      () async {
    await _sembrarPago(id: 1, monto: 2000, fecha: '2026-11-10');
    await _sembrarPago(id: 2, monto: 2000, fecha: '2026-11-11');
    // Primera recogida: 3000 (marca el pago 1 entero y
    // deja 1000 de resto sin ids).
    final uuid1 = await registrarEntregaEfectivo(
      entrenadorTelegramId: _tid,
      montoEntregado: 3000,
      autorDuenoId: _dueno,
      permitirAnticipada: true,
    );
    final p1 = await _payloadDeOp(uuid1);
    expect((p1['op_ids'] as Map)['pagos'], [1]);
    expect(p1['resto_sin_ids'], 1000);
    // El servidor aplica y el espejo baja con el pago 1
    // marcado: el libro deja de restarlo por id y el neto
    // es 2000 (pago 2) − 1000 (resto) = 1000.
    await _marcarEntregado(1);
    expect(await pendienteDeltaC1(_tid), 1000);
    // Segunda recogida: el resto exacto, sin anticipada.
    // El pago 2 (2000) NO se marca por ids: el marcado es
    // por filas enteras y una recogida de 1000 no parte un
    // pago de 2000 — viaja como resto_sin_ids y el neto
    // cierra igual (ese resto lo consume después el arqueo
    // al liquidar, no otra recogida).
    final uuid2 = await registrarEntregaEfectivo(
      entrenadorTelegramId: _tid,
      montoEntregado: 1000,
      autorDuenoId: _dueno,
    );
    final p2 = await _payloadDeOp(uuid2);
    expect((p2['op_ids'] as Map)['pagos'], isEmpty);
    expect(p2['resto_sin_ids'], 1000);
    expect(p2.containsKey('anticipada'), isFalse);
    // Cierre sin doble conteo: ningún id se marca dos
    // veces entre las dos recogidas; el total del libro
    // iguala el total de pagos; y el pendiente es 0 sin
    // marcar el pago 2: la contribución del libro (los
    // dos restos de 1000) cubre su bruto entero.
    final marcados = <int>[
      ...((p1['op_ids'] as Map)['pagos'] as List).cast<int>(),
      ...((p2['op_ids'] as Map)['pagos'] as List).cast<int>(),
    ];
    expect(marcados, [1]);
    final db = await LocalDb.instance.db;
    final libro = await db.query('entregas_efectivo');
    var totalLibro = 0.0;
    for (final f in libro) {
      totalLibro += (f['monto_entregado'] as num).toDouble();
    }
    expect(totalLibro, 4000);
    expect(await contribucionLibroC1(_tid), 2000);
    expect(await pendienteEntrega(_tid), 0);
  });

  test('E6 · CAMPO-15: el dueño no se registra recogida ni anticipada',
      () async {
    await expectLater(
      registrarEntregaEfectivo(
        entrenadorTelegramId: _dueno,
        montoEntregado: 100,
        autorDuenoId: _dueno,
        permitirAnticipada: true,
      ),
      throwsA(predicate(
          (e) => '$e'.contains('no se liquida a sí mismo'))),
    );
    final db = await LocalDb.instance.db;
    expect(await db.query('entregas_efectivo'), isEmpty);
    expect(await db.query('ops_queue'), isEmpty);
  });

  test('E7 · sin anticipada, el exceso se sigue rechazando', () async {
    await _sembrarPago(id: 1, monto: 1000, fecha: '2026-11-19');
    await expectLater(
      registrarEntregaEfectivo(
        entrenadorTelegramId: _tid,
        montoEntregado: 1500,
        autorDuenoId: _dueno,
      ),
      throwsA(predicate((e) => '$e'.contains('supera el pendiente'))),
    );
    final db = await LocalDb.instance.db;
    expect(await db.query('entregas_efectivo'), isEmpty);
  });

  group('Puras · filtrarEntrenadoresRecogida', () {
    test('roster: solo entrenadores válidos, nunca el dueño', () {
      final r = filtrarEntrenadoresRecogida([
        {'telegram_id': 735772141, 'nombre': 'Jc', 'rol': 'admin'},
        {'telegram_id': 111, 'nombre': 'Duany', 'rol': 'entrenador'},
        {'telegram_id': 222, 'nombre': 'Gabriel'},
        {'telegram_id': 333, 'nombre': 'Lector', 'rol': 'lector'},
        {
          'telegram_id': 444,
          'nombre': 'Bloq',
          'rol': 'entrenador',
          'bloqueado': true,
        },
        {'nombre': 'SinId', 'rol': 'entrenador'},
        {'telegram_id': '555', 'nombre': 'Str', 'rol': 'entrenador'},
        {'telegram_id': 111, 'nombre': 'Duplicado', 'rol': 'entrenador'},
      ], duenoTid: 735772141);
      expect([for (final t in r) t.telegramId], [111, 222, 555]);
    });

    test('CAMPO-15: el dueño sale aunque su rol diga entrenador',
        () {
      final r = filtrarEntrenadoresRecogida([
        {'telegram_id': 735772141, 'nombre': 'Jc', 'rol': 'entrenador'},
        {'telegram_id': 111, 'nombre': 'Duany', 'rol': 'entrenador'},
      ], duenoTid: null);
      expect([for (final t in r) t.telegramId], [111]);
    });
  });

  group('Puras · excesoRecogidoSinAplicar', () {
    test('la fórmula del exceso, sin negativos', () {
      expect(
          excesoRecogidoSinAplicar(
              contribucionLibro: 5000, listadoCup: 3000, arrastreCup: 0),
          2000);
      expect(
          excesoRecogidoSinAplicar(
              contribucionLibro: 5000, listadoCup: 5000, arrastreCup: 0),
          0);
      expect(
          excesoRecogidoSinAplicar(
              contribucionLibro: 5000, listadoCup: 3000, arrastreCup: 2500),
          0,
          reason: 'el arrastre absorbe parte de la contribución');
      expect(
          excesoRecogidoSinAplicar(
              contribucionLibro: 1000, listadoCup: 3000, arrastreCup: 0),
          0);
      expect(
          excesoRecogidoSinAplicar(
              contribucionLibro: 0, listadoCup: 0, arrastreCup: 0),
          0);
    });
  });
}
