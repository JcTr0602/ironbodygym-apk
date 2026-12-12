/// 1.37 (H4-B1) — batería de la ANULACIÓN de recogida
/// contra la capa de datos real (FFI + sesión de dueño de
/// mentira, el mismo arnés de recogida_137_test).
///
/// Qué fija, por la autoauditoría previa del carril:
/// - N1: anular una recogida anticipada (resto entero):
///   la fila local queda en forma anulada, la contribución
///   del libro cae a 0 en el acto y la op viaja con el
///   payload exacto.
/// - N2: anular una recogida con ids marcados: los ids
///   dejan de estar cubiertos y el pendiente vuelve
///   entero (sin doble conteo en ningún sentido).
/// - N3: la doble anulación se corta en local y solo
///   viaja UNA op.
/// - N4: con una anulación ya en cola para la misma
///   recogida, la segunda se corta SIN tocar la fila.
/// - N5: guardas — sin autor identificado, monto que no
///   cuadra con la fila y CAMPO-15 (el dueño como sujeto)
///   se cortan sin escribir nada.
/// - N6: la restauración desde el espejo (el camino del
///   rechazo en el servidor) deshace la escritura local:
///   la recogida vuelve a descontar.
/// - N7: restaurar sin fila en el espejo borra la fila
///   local (el trato de la casa a la op muerta).
/// - N8: el descarte de la op de anulación por el embudo
///   resolverEfectosOpMuerta (cancelOp) restaura la fila:
///   la anulación descartada no deja su forma pegada.
/// - Puras: la forma anulada se reconoce exacta (legado,
///   viva con ids, viva solo resto, resto negativo de
///   neteo, la fila real de producción y la anulada).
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

Future<Map<String, dynamic>> _filaLibro(String opUuid) async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('entregas_efectivo',
      where: 'op_uuid = ?', whereArgs: [opUuid]);
  expect(rows, hasLength(1), reason: 'la fila del libro existe');
  return rows.single;
}

Future<List<Map<String, dynamic>>> _opsAnulacion() async {
  final db = await LocalDb.instance.db;
  return db.query('ops_queue',
      where: 'tipo = ?', whereArgs: [kTipoOpAnularEntrega]);
}

Future<void> _sembrarEspejoEntrega({
  required int id,
  required String opUuid,
  required String? opIdsJson,
  required double? resto,
  double monto = 5000,
  int tid = _tid,
}) async {
  final db = await LocalDb.instance.db;
  await db.insert('espejo_entregas_efectivo', {
    'id': id,
    'data': jsonEncode({
      'id': id,
      'op_uuid': opUuid,
      'entrenador_telegram_id': tid,
      'monto_entregado': monto,
      'fecha_habana': '2026-11-19',
      'autor_dueno_id': _dueno,
      'movimiento': 'entrega_efectivo_dueno',
      'creada_ts': '2026-11-19T10:00:00',
      'op_ids_json': opIdsJson,
      'resto_sin_ids': resto,
    }),
    'sync_seq': id,
  });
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

  setUp(() async {
    await _limpiar();
  });

  tearDown(() async {
    await _esperarSyncInactivo();
  });

  group('Puras · la forma anulada se reconoce exacta', () {
    Map<String, dynamic> fila({
      double monto = 2000,
      Object? opIds = 'AUSENTE',
      double? resto = 0,
    }) =>
        {
          'op_uuid': 'x',
          'monto_entregado': monto,
          if (opIds != 'AUSENTE') 'op_ids_json': opIds,
          'resto_sin_ids': resto,
        };

    test('legado sin op_ids: no anulada, sí anulable', () {
      final f = fila(resto: null);
      expect(entregaC1Anulada(f), isFalse);
      expect(entregaC1Anulable(f), isTrue);
      expect(idsDeFilaEntregaC1(f), isNull);
    });

    test('viva con ids (la forma real de producción): no anulada',
        () {
      // La única fila real del libro (2026-11-12, Duany):
      // pagos [216] y resto 0 — NO es una anulada.
      final f = fila(opIds: '{"pagos":[216]}', resto: 0);
      expect(entregaC1Anulada(f), isFalse);
      expect(entregaC1Anulable(f), isTrue);
      expect(idsDeFilaEntregaC1(f)?['pagos'], [216]);
    });

    test('viva solo resto (anticipada): no anulada', () {
      final f = fila(
          monto: 5000,
          opIds: '{"pagos":[],"pagos_diarios":[],'
              '"ventas_suplementos":[],"servicio_ventas":[]}',
          resto: 5000);
      expect(entregaC1Anulada(f), isFalse);
      expect(entregaC1Anulable(f), isTrue);
    });

    test('resto negativo de neteo con listas vacías: no anulada',
        () {
      final f = fila(
          opIds: '{"pagos":[],"pagos_diarios":[],'
              '"ventas_suplementos":[],"servicio_ventas":[]}',
          resto: -500);
      expect(entregaC1Anulada(f), isFalse,
          reason: 'un resto vivo (aunque negativo) no es la '
              'forma anulada: la anulada tiene resto 0');
    });

    test('anulada exacta: listas vacías y resto 0', () {
      final f = fila(
          opIds: '{"pagos":[],"pagos_diarios":[],'
              '"ventas_suplementos":[],"servicio_ventas":[]}',
          resto: 0);
      expect(entregaC1Anulada(f), isTrue);
      expect(entregaC1Anulable(f), isFalse);
    });

    test('monto 0 con listas vacías: no es fila viva ni anulada',
        () {
      final f = fila(
          monto: 0,
          opIds: '{"pagos":[],"pagos_diarios":[],'
              '"ventas_suplementos":[],"servicio_ventas":[]}',
          resto: 0);
      expect(entregaC1Anulada(f), isFalse);
      expect(entregaC1Anulable(f), isFalse);
    });
  });

  test(
      'N1 · anular una anticipada: deja de descontar en el '
      'acto y la op viaja con el payload exacto', () async {
    final uuidReg = await registrarEntregaEfectivo(
      entrenadorTelegramId: _tid,
      montoEntregado: 5000,
      autorDuenoId: _dueno,
      permitirAnticipada: true,
    );
    expect(await contribucionLibroC1(_tid), 5000);
    final uuidAnul = await anularEntregaEfectivo(
      entregaOpUuid: uuidReg,
      entrenadorTelegramId: _tid,
      montoEntregado: 5000,
      autorDuenoId: _dueno,
    );
    final fila = await _filaLibro(uuidReg);
    expect(entregaC1Anulada(fila), isTrue);
    expect(await contribucionLibroC1(_tid), 0,
        reason: 'la anulada no resta ni un centavo');
    expect(await pendienteDeltaC1(_tid), 0);
    final ops = await _opsAnulacion();
    expect(ops, hasLength(1));
    expect(ops.single['op_uuid'], uuidAnul);
    final p = jsonDecode(ops.single['payload'] as String)
        as Map<String, dynamic>;
    expect(p['entrega_op_uuid'], uuidReg);
    expect(p['entrenador_id'], _tid);
    expect(p['monto_entregado'], 5000);
    expect(p['autor_dueno_id'], _dueno);
    final hist = await historialEntregasC1(_tid);
    expect(hist, hasLength(1));
    expect(entregaC1Anulada(hist.single), isTrue,
        reason: 'el historial la enseña como anulada');
  });

  test(
      'N2 · anular una recogida con ids marcados devuelve '
      'el pendiente entero', () async {
    await _sembrarPago(id: 1, monto: 2000, fecha: '2026-11-10');
    await _sembrarPago(id: 2, monto: 2000, fecha: '2026-11-11');
    final uuidReg = await registrarEntregaEfectivo(
      entrenadorTelegramId: _tid,
      montoEntregado: 2000,
      autorDuenoId: _dueno,
    );
    expect(await idsCubiertosLibroC1(_tid), contains('pagos:1'));
    expect(await pendienteDeltaC1(_tid), 2000);
    await anularEntregaEfectivo(
      entregaOpUuid: uuidReg,
      entrenadorTelegramId: _tid,
      montoEntregado: 2000,
      autorDuenoId: _dueno,
    );
    expect(await idsCubiertosLibroC1(_tid),
        isNot(contains('pagos:1')),
        reason: 'el pago 1 vuelve a estar descubierto');
    expect(await contribucionLibroC1(_tid), 0);
    expect(await pendienteDeltaC1(_tid), 4000,
        reason: 'los dos pagos vuelven a deber enteros');
  });

  test(
      'N3 · doble anulación: la segunda se corta y solo '
      'viaja una op', () async {
    final uuidReg = await registrarEntregaEfectivo(
      entrenadorTelegramId: _tid,
      montoEntregado: 5000,
      autorDuenoId: _dueno,
      permitirAnticipada: true,
    );
    await anularEntregaEfectivo(
      entregaOpUuid: uuidReg,
      entrenadorTelegramId: _tid,
      montoEntregado: 5000,
      autorDuenoId: _dueno,
    );
    await expectLater(
      anularEntregaEfectivo(
        entregaOpUuid: uuidReg,
        entrenadorTelegramId: _tid,
        montoEntregado: 5000,
        autorDuenoId: _dueno,
      ),
      throwsA(isA<Exception>()),
    );
    expect(await _opsAnulacion(), hasLength(1));
  });

  test(
      'N4 · anulación ya en cola: se corta SIN tocar la '
      'fila', () async {
    final uuidReg = await registrarEntregaEfectivo(
      entrenadorTelegramId: _tid,
      montoEntregado: 5000,
      autorDuenoId: _dueno,
      permitirAnticipada: true,
    );
    final db = await LocalDb.instance.db;
    await db.insert('ops_queue', {
      'op_uuid': 'anulacion-ya-en-cola',
      'tipo': kTipoOpAnularEntrega,
      'payload': jsonEncode(payloadAnularEntrega(
        entregaOpUuid: uuidReg,
        entrenadorTelegramId: _tid,
        montoEntregado: 5000,
        fechaHoraHabana: '2026-11-19T10:00:00',
        autorDuenoId: _dueno,
      )),
      'estado': 'pendiente',
      'creada_ts': '2026-11-19T10:00:00',
    });
    await expectLater(
      anularEntregaEfectivo(
        entregaOpUuid: uuidReg,
        entrenadorTelegramId: _tid,
        montoEntregado: 5000,
        autorDuenoId: _dueno,
      ),
      throwsA(predicate((Object e) => '$e'.contains('en cola'))),
    );
    final fila = await _filaLibro(uuidReg);
    expect(entregaC1Anulada(fila), isFalse,
        reason: 'la guarda cortó antes de escribir');
    expect(await contribucionLibroC1(_tid), 5000);
  });

  test(
      'N5 · guardas: sin autor, monto que no cuadra y '
      'CAMPO-15 no escriben nada', () async {
    final uuidReg = await registrarEntregaEfectivo(
      entrenadorTelegramId: _tid,
      montoEntregado: 5000,
      autorDuenoId: _dueno,
      permitirAnticipada: true,
    );
    await expectLater(
      anularEntregaEfectivo(
        entregaOpUuid: uuidReg,
        entrenadorTelegramId: _tid,
        montoEntregado: 5000,
        autorDuenoId: 0,
      ),
      throwsA(isA<Exception>()),
      reason: 'sin el Telegram ID del dueño no se encola',
    );
    await expectLater(
      anularEntregaEfectivo(
        entregaOpUuid: uuidReg,
        entrenadorTelegramId: _tid,
        montoEntregado: 4000,
        autorDuenoId: _dueno,
      ),
      throwsA(isA<Exception>()),
      reason: 'el monto debe cuadrar con la fila del libro',
    );
    await expectLater(
      anularEntregaEfectivo(
        entregaOpUuid: uuidReg,
        entrenadorTelegramId: _dueno,
        montoEntregado: 5000,
        autorDuenoId: _dueno,
      ),
      throwsA(isA<Exception>()),
      reason: 'CAMPO-15: el dueño nunca es sujeto de entrega',
    );
    expect(await _opsAnulacion(), isEmpty);
    expect(await contribucionLibroC1(_tid), 5000,
        reason: 'la recogida sigue viva tras las guardas');
  });

  test(
      'N6 · con el espejo presente, la anulación descuenta '
      'en el acto y la restauración la deshace', () async {
    final uuidReg = await registrarEntregaEfectivo(
      entrenadorTelegramId: _tid,
      montoEntregado: 5000,
      autorDuenoId: _dueno,
      permitirAnticipada: true,
    );
    // El espejo ya bajó con la recogida VIVA (el caso
    // normal: se registró ayer, hoy ya está en el espejo).
    final filaLocal = await _filaLibro(uuidReg);
    await _sembrarEspejoEntrega(
      id: 9901,
      opUuid: uuidReg,
      opIdsJson: filaLocal['op_ids_json'] as String?,
      resto: 5000,
    );
    await anularEntregaEfectivo(
      entregaOpUuid: uuidReg,
      entrenadorTelegramId: _tid,
      montoEntregado: 5000,
      autorDuenoId: _dueno,
    );
    expect(await contribucionLibroC1(_tid), 0,
        reason: 'la forma anulada local gana al espejo vivo '
            'mientras la op viaja (H4-B1)');
    expect(await idsCubiertosLibroC1(_tid), isEmpty);
    // El servidor la rechaza (ya consumida): la fila local
    // se restaura desde el espejo y vuelve a descontar.
    await LocalDb.instance
        .restaurarEntregaEfectivoDesdeEspejo(uuidReg);
    final fila = await _filaLibro(uuidReg);
    expect(entregaC1Anulada(fila), isFalse);
    expect(fila['resto_sin_ids'], 5000);
    expect(await contribucionLibroC1(_tid), 5000);
  });

  test(
      'N7 · restaurar sin fila en el espejo borra la fila '
      'local', () async {
    final uuidReg = await registrarEntregaEfectivo(
      entrenadorTelegramId: _tid,
      montoEntregado: 5000,
      autorDuenoId: _dueno,
      permitirAnticipada: true,
    );
    await anularEntregaEfectivo(
      entregaOpUuid: uuidReg,
      entrenadorTelegramId: _tid,
      montoEntregado: 5000,
      autorDuenoId: _dueno,
    );
    // 1.38 (ARGON-137 M3): la restauración sin espejo solo
    // borra cuando el REGISTRO murió (rechazado/descartado);
    // con el registro vivo, la fila se reconstruye de su
    // payload (rama cubierta por el test M3 de
    // argon137_dinero). N7 fija la rama de borrado — la de
    // «la entrega rechazada» de su propio enunciado — así
    // que el registro se marca rechazado antes de restaurar.
    final dbReg = await LocalDb.instance.db;
    await dbReg.update('ops_queue', {'estado': 'rechazada'},
        where: 'op_uuid = ?', whereArgs: [uuidReg]);
    await LocalDb.instance
        .restaurarEntregaEfectivoDesdeEspejo(uuidReg);
    final db = await LocalDb.instance.db;
    expect(await db.query('entregas_efectivo'), isEmpty,
        reason: 'sin espejo que la sostenga, la fila local '
            'muere como la de la entrega rechazada');
  });

  test(
      'N8 · descartar la op de anulación (cancelOp) '
      'restaura la fila desde el espejo', () async {
    final uuidReg = await registrarEntregaEfectivo(
      entrenadorTelegramId: _tid,
      montoEntregado: 5000,
      autorDuenoId: _dueno,
      permitirAnticipada: true,
    );
    final filaLocal = await _filaLibro(uuidReg);
    await _sembrarEspejoEntrega(
      id: 9902,
      opUuid: uuidReg,
      opIdsJson: filaLocal['op_ids_json'] as String?,
      resto: 5000,
    );
    final uuidAnul = await anularEntregaEfectivo(
      entregaOpUuid: uuidReg,
      entrenadorTelegramId: _tid,
      montoEntregado: 5000,
      autorDuenoId: _dueno,
    );
    expect(await contribucionLibroC1(_tid), 0);
    // Determinismo (arreglo del rojo N8 de la cadena 1.49):
    // registrar/anular disparan el push en segundo plano y
    // su ciclo puede reclamar la op antes del descarte,
    // dejándola 'enviada' — en vuelo y NO cancelable por
    // diseño (el servidor pudo aplicarla; el motor la trata
    // como «no cancelable» hasta verificarla). El test
    // corría esa carrera y su veredicto dependía de la carga
    // de la máquina: rojo sostenido en el entorno cargado de
    // la cadena, verde en vacío (la «bisección» que culpó a
    // un commit de UI era este azar). La premisa de N8 es la
    // op que muere SIN aplicarse: se espera a que el motor
    // quede inactivo y, si el ciclo la reclamó, se le
    // devuelve el 'pendiente' que el destrabe real le daría
    // al confirmar que el servidor no la conoce (el falso
    // nunca confirma ops) — el mismo gesto con el que N7
    // siembra el 'rechazada' de su rama.
    await _esperarSyncInactivo();
    final dbN8 = await LocalDb.instance.db;
    await dbN8.update('ops_queue', {'estado': 'pendiente'},
        where: "op_uuid = ? AND estado = 'enviada'",
        whereArgs: [uuidAnul]);
    expect(await LocalDb.instance.cancelOp(uuidAnul), isTrue);
    final fila = await _filaLibro(uuidReg);
    expect(entregaC1Anulada(fila), isFalse,
        reason: 'el embudo de descarte restauró la recogida');
    expect(await contribucionLibroC1(_tid), 5000);
    expect(await _opsAnulacion(), isEmpty);
  });
}
