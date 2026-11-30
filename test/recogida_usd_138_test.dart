/// 1.38 — batería de la recogida anticipada en USD (pieza
/// de app sobre el contrato del servidor ya desplegado,
/// INFORME_SERVIDOR §4 de la carpeta de la pieza): la
/// cadena CUP espejada en USD, sin mezclar monedas.
///
/// Qué fija:
/// - Puras: los payloads de liquidar/anular llevan la
///   clave `moneda` cuando se les pasa (y no la inventan
///   sin ella: compatibilidad con el contrato); la fusión
///   del libro conserva la moneda del espejo y normaliza
///   la ausente a 'CUP'; la línea USD del selector.
/// - U1: anticipada USD sin pendiente USD: fila del libro
///   en USD con el resto entero, op con moneda + marca,
///   exceso «Recogido sin aplicar» visible SOLO en USD.
/// - U2: las ventas USD que llegan después consumen la
///   anticipada solas (el exceso baja hasta 0); el CUP
///   nunca se entera.
/// - U3: recogida USD normal contra una venta USD: FIFO
///   la marca, resto 0, sin marca anticipada, y el
///   pendiente USD queda en 0 por el libro.
/// - U4: no mezcla — con pago CUP y venta USD vivos, la
///   recogida USD no toca el pendiente ni el libro CUP;
///   sin marca anticipada, el exceso USD se rechaza.
/// - U5: anulación USD: la op lleva la moneda de la fila,
///   la fila local queda en su forma anulada y el exceso
///   USD desaparece; la anulación CUP sigue intacta.
/// - UI: el diálogo ofrece el selector CUP/USD siempre,
///   enseña y prellena las cifras DE la moneda elegida y
///   avisa la elección por su canal; el diálogo de
///   anulación rotula la moneda de la recogida.
///
/// El arnés (servidor falso + sesión de dueño + FFI) es
/// el de recogida_137_test, copiado: es el patrón del
/// área para ejercitar registrarEntregaEfectivo de
/// verdad, con su motor de sync en segundo plano.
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
    'espejo_entregas_efectivo_usd',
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

/// Siembra una venta de suplementos en el espejo por la
/// vía sancionada (upsertMirror puebla la columna
/// `moneda`, que es por la que filtran
/// ventasSuplementosCup/Usd).
Future<void> _sembrarVenta({
  required int id,
  required double total,
  required String moneda,
  required String fecha,
  int tid = _tid,
}) async {
  await LocalDb.instance.upsertMirror('ventas_suplementos', id, {
    'id': id,
    'registrado_por': tid,
    'registrado_por_nombre': 'Entrenador $tid',
    'precio': total,
    'cantidad': 1,
    'total': total,
    'moneda': moneda,
    'metodo': 'efectivo',
    'entregado': 0,
    'fecha': fecha,
  }, 9000 + id);
}

Future<Map<String, dynamic>> _payloadDeOpAnular(String opUuid) async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('ops_queue',
      where: 'op_uuid = ?', whereArgs: [opUuid]);
  expect(rows, hasLength(1), reason: 'la op de anulación quedó encolada');
  expect(rows.single['tipo'], kTipoOpAnularEntrega);
  return jsonDecode(rows.single['payload'] as String)
      as Map<String, dynamic>;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('puras · payloads, fusión y textos', () {
    test('payloadLiquidarEntrega: la moneda viaja cuando se pasa', () {
      final conUsd = payloadLiquidarEntrega(
        entrenadorTelegramId: _tid,
        montoEntregado: 100,
        fechaHoraHabana: '2026-11-21T10:00:00-05:00',
        autorDuenoId: _dueno,
        moneda: 'USD',
      );
      expect(conUsd['moneda'], 'USD');
      // Sin moneda pedida, la clave no se inventa: el
      // contrato la lee ausente = CUP.
      final sin = payloadLiquidarEntrega(
        entrenadorTelegramId: _tid,
        montoEntregado: 100,
        fechaHoraHabana: '2026-11-21T10:00:00-05:00',
        autorDuenoId: _dueno,
      );
      expect(sin.containsKey('moneda'), isFalse);
    });

    test('payloadAnularEntrega: la moneda viaja cuando se pasa', () {
      final conUsd = payloadAnularEntrega(
        entregaOpUuid: 'uuid-x',
        entrenadorTelegramId: _tid,
        montoEntregado: 100,
        fechaHoraHabana: '2026-11-21T10:00:00-05:00',
        autorDuenoId: _dueno,
        moneda: 'USD',
      );
      expect(conUsd['moneda'], 'USD');
      final sin = payloadAnularEntrega(
        entregaOpUuid: 'uuid-x',
        entrenadorTelegramId: _tid,
        montoEntregado: 100,
        fechaHoraHabana: '2026-11-21T10:00:00-05:00',
        autorDuenoId: _dueno,
      );
      expect(sin.containsKey('moneda'), isFalse);
    });

    test('fusionarEntregasEfectivo conserva la moneda del espejo', () {
      Map<String, dynamic> filaEspejo({String? moneda}) => {
            'op_uuid': 'uuid-fusion',
            'entrenador_telegram_id': _tid,
            'monto_entregado': 50,
            'fecha_habana': '2026-11-21',
            'autor_dueno_id': _dueno,
            'movimiento': 'entrega_efectivo_dueno',
            'creada_ts': '2026-11-21T10:00:00-05:00',
            'op_ids_json': null,
            'resto_sin_ids': 50,
            if (moneda != null) 'moneda': moneda,
          };
      final usd = fusionarEntregasEfectivo(
          const [], [filaEspejo(moneda: 'USD')]);
      expect(usd.single['moneda'], 'USD');
      // Sin clave (espejo anterior a la pieza): CUP.
      final legado = fusionarEntregasEfectivo(
          const [], [filaEspejo()]);
      expect(legado.single['moneda'], 'CUP');
    });

    test('lineaUsdOpcionRecogida: solo dice lo que hay', () {
      expect(lineaUsdOpcionRecogida(0, 0), isNull);
      expect(lineaUsdOpcionRecogida(30, 0),
          'Pendiente USD: ${fmtMonto(30)} USD');
      expect(lineaUsdOpcionRecogida(0, 10),
          'Recogido sin aplicar: ${fmtMonto(10)} USD');
      final ambas = lineaUsdOpcionRecogida(30, 10)!;
      expect(ambas, contains('Pendiente USD'));
      expect(ambas, contains('Recogido sin aplicar'));
    });

    // ARGON-USD-APP 2.5: «Sin pendiente» (CUP) no puede
    // encabezar una fila que sí tiene pendiente USD.
    test('subtituloSelectorRecogida: sin contradicción entre líneas',
        () {
      expect(subtituloSelectorRecogida('Sin pendiente', null),
          'Sin pendiente');
      expect(
          subtituloSelectorRecogida(
              'Sin pendiente', 'Pendiente USD: 30 USD'),
          'Pendiente USD: 30 USD',
          reason: 'con algo en USD, el «Sin pendiente» a '
              'secas sobra: la línea USD ya dice lo que hay');
      expect(
          subtituloSelectorRecogida(
              'Pendiente: 2000 CUP', 'Pendiente USD: 30 USD'),
          'Pendiente: 2000 CUP\nPendiente USD: 30 USD');
      expect(subtituloSelectorRecogida('Pendiente: 2000 CUP', null),
          'Pendiente: 2000 CUP');
    });

    // ARGON-USD-APP 5.1: el prellenado conserva los
    // centavos exactos del pendiente.
    test('textoPrellenadoRecogida: entero sin decimales, '
        'centavos con dos', () {
      expect(textoPrellenadoRecogida(30), '30');
      expect(textoPrellenadoRecogida(2000), '2000');
      expect(textoPrellenadoRecogida(12.50), '12.50');
      expect(textoPrellenadoRecogida(12.05), '12.05');
      expect(textoPrellenadoRecogida(0.5), '0.50');
    });
  });

  group('datos · la cadena USD contra la BD real', () {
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
      // El ÚNICO reset del archivo (patrón de la 137).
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

    test('U1 · anticipada USD sin pendiente: libro, op y exceso en USD',
        () async {
      expect(await pendienteEntregaUsd(_tid), 0);
      final uuid = await registrarEntregaEfectivo(
        entrenadorTelegramId: _tid,
        montoEntregado: 100,
        autorDuenoId: _dueno,
        permitirAnticipada: true,
        moneda: 'USD',
      );
      final db = await LocalDb.instance.db;
      final libro = await db.query('entregas_efectivo');
      expect(libro, hasLength(1));
      expect(libro.single['moneda'], 'USD');
      expect(libro.single['monto_entregado'], 100);
      expect(libro.single['resto_sin_ids'], 100);
      final payload = await _payloadDeOp(uuid);
      expect(payload['moneda'], 'USD');
      expect(payload['anticipada'], isTrue);
      expect(payload['resto_sin_ids'], 100);
      final opIds = payload['op_ids'] as Map<String, dynamic>;
      for (final lista in opIds.values) {
        expect(lista as List, isEmpty);
      }
      // El pendiente USD sigue en 0 (piso) y el exceso se
      // ve SOLO en el mapa USD.
      expect(await pendienteEntregaUsd(_tid), 0);
      expect(await recogidoSinAplicarPorEntrenador(moneda: 'USD'),
          {_tid: 100.0});
      expect(await recogidoSinAplicarPorEntrenador(), isEmpty);
      expect(await pendienteEntrega(_tid), 0);
    });

    test('U2 · las ventas USD que llegan después consumen la anticipada',
        () async {
      await registrarEntregaEfectivo(
        entrenadorTelegramId: _tid,
        montoEntregado: 100,
        autorDuenoId: _dueno,
        permitirAnticipada: true,
        moneda: 'USD',
      );
      // Llega una venta USD de 60: neto 0, exceso 40.
      await _sembrarVenta(
          id: 501, total: 60, moneda: 'USD', fecha: '2026-11-21');
      expect(await pendienteEntregaUsd(_tid), 0);
      expect(await recogidoSinAplicarPorEntrenador(moneda: 'USD'),
          {_tid: 40.0});
      // Llegan 40 más: la anticipada queda cubierta entera.
      await _sembrarVenta(
          id: 502, total: 40, moneda: 'USD', fecha: '2026-11-21');
      expect(await pendienteEntregaUsd(_tid), 0);
      expect(await recogidoSinAplicarPorEntrenador(moneda: 'USD'),
          isEmpty);
      // Y lo que pase de la recogida es pendiente limpio.
      await _sembrarVenta(
          id: 503, total: 25, moneda: 'USD', fecha: '2026-11-21');
      expect(await pendienteEntregaUsd(_tid), 25);
      // El CUP jamás se enteró.
      expect(await pendienteEntrega(_tid), 0);
      expect(await recogidoSinAplicarPorEntrenador(), isEmpty);
    });

    test('U3 · recogida USD normal: FIFO marca la venta, resto 0',
        () async {
      await _sembrarVenta(
          id: 510, total: 30, moneda: 'USD', fecha: '2026-11-20');
      expect(await pendienteEntregaUsd(_tid), 30);
      final uuid = await registrarEntregaEfectivo(
        entrenadorTelegramId: _tid,
        montoEntregado: 30,
        autorDuenoId: _dueno,
        moneda: 'USD',
      );
      final payload = await _payloadDeOp(uuid);
      expect(payload['moneda'], 'USD');
      expect(payload.containsKey('anticipada'), isFalse,
          reason: 'sin sobregiro no hay marca anticipada');
      expect(payload['resto_sin_ids'], 0);
      final opIds = payload['op_ids'] as Map<String, dynamic>;
      expect(opIds['ventas_suplementos'], [510]);
      expect(opIds['pagos'], isEmpty);
      expect(opIds['pagos_diarios'], isEmpty);
      expect(opIds['servicio_ventas'], isEmpty);
      final db = await LocalDb.instance.db;
      final libro = await db.query('entregas_efectivo');
      expect(libro.single['moneda'], 'USD');
      // El libro cubre la venta aún sin marcar: pendiente 0.
      expect(await pendienteEntregaUsd(_tid), 0);
      expect(await recogidoSinAplicarPorEntrenador(moneda: 'USD'),
          isEmpty);
    });

    test('U4 · no mezcla: la recogida USD no toca el CUP (y viceversa)',
        () async {
      await _sembrarPago(id: 1, monto: 2000, fecha: '2026-11-19');
      await _sembrarVenta(
          id: 520, total: 30, moneda: 'USD', fecha: '2026-11-20');
      expect(await pendienteEntrega(_tid), 2000);
      expect(await pendienteEntregaUsd(_tid), 30);
      await registrarEntregaEfectivo(
        entrenadorTelegramId: _tid,
        montoEntregado: 30,
        autorDuenoId: _dueno,
        moneda: 'USD',
      );
      // CUP intacto en pendiente, libro e ids cubiertos.
      expect(await pendienteEntrega(_tid), 2000);
      expect(await contribucionLibroC1(_tid), 0);
      expect(await idsCubiertosLibroC1(_tid),
          isNot(contains('ventas_suplementos:520')));
      expect(await contribucionLibroC1(_tid, moneda: 'USD'), 30);
      expect(await idsCubiertosLibroC1(_tid, moneda: 'USD'),
          contains('ventas_suplementos:520'));
      // Sin marca anticipada, el exceso USD se sigue
      // rechazando (la validación de siempre, en su moneda).
      await expectLater(
        registrarEntregaEfectivo(
          entrenadorTelegramId: _tid,
          montoEntregado: 10,
          autorDuenoId: _dueno,
          moneda: 'USD',
        ),
        throwsA(anything),
      );
      // Y la recogida CUP de siempre sigue su camino.
      final uuidCup = await registrarEntregaEfectivo(
        entrenadorTelegramId: _tid,
        montoEntregado: 2000,
        autorDuenoId: _dueno,
      );
      final payloadCup = await _payloadDeOp(uuidCup);
      expect(payloadCup['moneda'], 'CUP');
      final opIdsCup = payloadCup['op_ids'] as Map<String, dynamic>;
      expect(opIdsCup['pagos'], [1]);
      expect(await pendienteEntrega(_tid), 0);
    });

    test('U5 · anulación USD: op con su moneda y exceso que desaparece',
        () async {
      final uuid = await registrarEntregaEfectivo(
        entrenadorTelegramId: _tid,
        montoEntregado: 100,
        autorDuenoId: _dueno,
        permitirAnticipada: true,
        moneda: 'USD',
      );
      expect(await recogidoSinAplicarPorEntrenador(moneda: 'USD'),
          {_tid: 100.0});
      final uuidAnulacion = await anularEntregaEfectivo(
        entregaOpUuid: uuid,
        entrenadorTelegramId: _tid,
        montoEntregado: 100,
        autorDuenoId: _dueno,
      );
      final payload = await _payloadDeOpAnular(uuidAnulacion);
      expect(payload['moneda'], 'USD');
      expect(payload['entrega_op_uuid'], uuid);
      // La fila local quedó en su forma anulada y ya no
      // descuenta en ninguna moneda.
      final db = await LocalDb.instance.db;
      final libro = await db.query('entregas_efectivo');
      expect(libro, hasLength(1));
      expect(entregaC1Anulada(libro.single), isTrue);
      expect(await recogidoSinAplicarPorEntrenador(moneda: 'USD'),
          isEmpty);
      expect(await pendienteEntregaUsd(_tid), 0);
    });

    // ARGON-USD-APP 3.1 [el BLOQUEANTE]: el arqueo USD
    // resta su libro — venta USD 100 con recogida USD 40
    // ya registrada: el esperado de la liquidación es 60,
    // como el pendiente, no 100.
    test('U6 · pendienteArqueo descuenta el libro USD', () async {
      await _sembrarVenta(
          id: 530, total: 100, moneda: 'USD', fecha: '2026-11-20');
      await registrarEntregaEfectivo(
        entrenadorTelegramId: _tid,
        montoEntregado: 40,
        autorDuenoId: _dueno,
        moneda: 'USD',
      );
      expect(await pendienteEntregaUsd(_tid), 60);
      final arq = await pendienteArqueo(_tid);
      expect(arq.usd, 60,
          reason: 'el arqueo es la base del monto_esperado '
              'de liquidar_caja: sin restar el libro USD, la '
              'liquidación nace descuadrada contra el servidor');
      expect(arq.cup, 0);
    });

    // ARGON-USD-APP 3.3 (destapado por su pregunta Q3):
    // el total_usd del agrupado por entrenador resta su
    // libro, como el total CUP resta el suyo.
    test('U7 · pendientePorEntrenador: total_usd neto de su libro',
        () async {
      await _sembrarVenta(
          id: 531, total: 100, moneda: 'USD', fecha: '2026-11-20');
      await registrarEntregaEfectivo(
        entrenadorTelegramId: _tid,
        montoEntregado: 40,
        autorDuenoId: _dueno,
        moneda: 'USD',
      );
      final lista = await pendientePorEntrenador();
      final e = lista.singleWhere((x) => x['id'] == _tid);
      expect(e['total_usd'], 60,
          reason: 'el agrupado no puede diverger de '
              'pendienteEntregaUsd sobre el mismo libro');
      expect(await pendienteRecogerUsd(), 60);
    });

    // ARGON-USD-APP 3.2: la moneda se normaliza a la
    // entrada de las funciones del libro.
    test('U8 · moneda sin normalizar no devuelve cero silencioso',
        () async {
      await _sembrarVenta(
          id: 532, total: 100, moneda: 'USD', fecha: '2026-11-20');
      await registrarEntregaEfectivo(
        entrenadorTelegramId: _tid,
        montoEntregado: 40,
        autorDuenoId: _dueno,
        moneda: 'USD',
      );
      expect(await contribucionLibroC1(_tid, moneda: 'usd'), 40);
      expect(await contribucionLibroC1(_tid, moneda: ' USD '), 40);
      // Los ids cubiertos: se siembra la fila del libro
      // tal como queda tras una cobertura entera (con el
      // FIFO de registrar, el dinero parcial va al resto
      // y nunca a los ids; el estado «id cubierto» se
      // fija aquí directo, que es lo que la función lee).
      final dbU8 = await LocalDb.instance.db;
      await dbU8.insert('entregas_efectivo', {
        'op_uuid': 'op-u8-ids',
        'entrenador_telegram_id': _tid,
        'monto_entregado': 100.0,
        'fecha_habana': '2026-11-20',
        'autor_dueno_id': _dueno,
        'creada_ts': '2026-11-20T11:00:00-05:00',
        'op_ids_json': jsonEncode({
          'pagos': [],
          'pagos_diarios': [],
          'ventas_suplementos': [532],
          'servicio_ventas': [],
        }),
        'resto_sin_ids': 0.0,
        'moneda': 'USD',
      });
      expect(await idsCubiertosLibroC1(_tid, moneda: 'usd'),
          contains('ventas_suplementos:532'));
      expect(await idsCubiertosLibroC1(_tid, moneda: 'usd'),
          await idsCubiertosLibroC1(_tid, moneda: 'USD'),
          reason: 'sin normalizar y normalizada deben '
              'devolver exactamente lo mismo');
      // La foto del exceso, también con la moneda sin
      // normalizar (otro entrenador, anticipada limpia).
      await registrarEntregaEfectivo(
        entrenadorTelegramId: 222,
        montoEntregado: 25,
        autorDuenoId: _dueno,
        permitirAnticipada: true,
        moneda: 'USD',
      );
      final mapaUsd =
          await recogidoSinAplicarPorEntrenador(moneda: 'usd');
      expect(mapaUsd[222], 25.0,
          reason: 'la foto del exceso también normaliza: '
              'con «usd» encuentra la anticipada de 222');
    });

    // ARGON-USD-APP (espejo USD): una recogida USD hecha
    // en OTRO dispositivo solo existe en la gemela local
    // (sync_entregas_efectivo_usd en el servidor). Debe
    // entrar en la fusión como USD: descuenta del
    // pendiente USD y NUNCA del CUP.
    test('U9 · la fila de la gemela USD descuenta de USD, '
        'no de CUP', () async {
      await _sembrarVenta(
          id: 533, total: 100, moneda: 'USD', fecha: '2026-11-20');
      await _sembrarPago(id: 77, monto: 2000, fecha: '2026-11-20');
      final docVacio = jsonEncode({
        'pagos': [],
        'pagos_diarios': [],
        'ventas_suplementos': [],
        'servicio_ventas': [],
      });
      await LocalDb.instance
          .upsertMirror('espejo_entregas_efectivo_usd', 9002, {
        'op_uuid': 'op-usd-espejo',
        'entrenador_telegram_id': _tid,
        'monto_entregado': 40,
        'fecha_habana': '2026-11-21',
        'autor_dueno_id': _dueno,
        'movimiento': 'entrega_efectivo_dueno',
        'creada_ts': '2026-11-21T09:00:00-05:00',
        'op_ids_json': docVacio,
        'resto_sin_ids': 40,
        'moneda': 'USD',
      }, 9002);
      expect(await contribucionLibroC1(_tid, moneda: 'USD'), 40,
          reason: 'la gemela alimenta el libro USD');
      expect(await pendienteEntregaUsd(_tid), 60);
      expect(await contribucionLibroC1(_tid), 0,
          reason: 'la fila USD no descuenta del libro CUP');
      expect(await pendienteEntrega(_tid), 2000,
          reason: 'el pendiente CUP queda intacto');
      final hist = await historialEntregasC1(_tid);
      final fila = hist
          .singleWhere((f) => '${f['op_uuid']}' == 'op-usd-espejo');
      expect(LocalDb.monedaDe(fila), 'USD');
      expect(await entrenadoresConEntregasC1(), contains(_tid));
      // La misma recogida como fila LOCAL (el teléfono
      // que la registró): la fusión la cuenta UNA vez.
      final db = await LocalDb.instance.db;
      await db.insert('entregas_efectivo', {
        'op_uuid': 'op-usd-espejo',
        'entrenador_telegram_id': _tid,
        'monto_entregado': 40.0,
        'fecha_habana': '2026-11-21',
        'autor_dueno_id': _dueno,
        'creada_ts': '2026-11-21T09:00:00-05:00',
        'op_ids_json': docVacio,
        'resto_sin_ids': 40.0,
        'moneda': 'USD',
      });
      expect(await contribucionLibroC1(_tid, moneda: 'USD'), 40,
          reason: 'local + gemela con el mismo op_uuid '
              'cuentan una sola vez');
      expect(await pendienteEntregaUsd(_tid), 60);
    });
  });

  group('UI · el diálogo con moneda', () {
    testWidgets('el selector USD enseña y prellena SUS cifras',
        (tester) async {
      String? monedaAvisada;
      String? resultado;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                resultado = await showDialog<String>(
                  context: ctx,
                  builder: (_) => DialogoRegistrarRecogida(
                    nombre: 'Duany',
                    pendiente: 2000,
                    pendienteUsd: 30,
                    onMonedaCambia: (m) => monedaAvisada = m,
                  ),
                );
              },
              child: const Text('abrir'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      // Nace en CUP, con sus cifras.
      expect(
          find.text('Pendiente visible: ${fmtMonto(2000)} CUP'),
          findsOneWidget);
      expect(find.text('Monto recogido (CUP)'), findsOneWidget);
      // Al elegir USD, todo pasa a ser de esa moneda.
      await tester.tap(find.text('USD'));
      await tester.pumpAndSettle();
      expect(monedaAvisada, 'USD');
      expect(find.text('Pendiente visible: ${fmtMonto(30)} USD'),
          findsOneWidget);
      expect(find.text('Monto recogido (USD)'), findsOneWidget);
      final campo = tester.widget<TextField>(find.byType(TextField));
      expect(campo.controller?.text, '30',
          reason: 'el prellenado es el pendiente USD, no el CUP');
      await tester.enterText(find.byType(TextField), '25');
      // 1.41 (pieza 9c): confirmar deslizando.
      await tester.ensureVisible(
          find.byKey(const ValueKey('deslizar-pulgar')));
      await tester.pumpAndSettle();
      await tester.drag(
          find.byKey(const ValueKey('deslizar-pulgar')),
          const Offset(600, 0));
      await tester.pumpAndSettle();
      expect(resultado, '25');
    });

    // ARGON-USD-APP 5.1: con centavos, el prellenado al
    // cambiar a USD es el pendiente EXACTO (12.50), no el
    // redondeo a entero que fabricaba la anticipada falsa.
    testWidgets('el prellenado USD conserva los centavos',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                await showDialog<String>(
                  context: ctx,
                  builder: (_) => const DialogoRegistrarRecogida(
                    nombre: 'Duany',
                    pendiente: 0,
                    pendienteUsd: 12.50,
                  ),
                );
              },
              child: const Text('abrir'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('USD'));
      await tester.pumpAndSettle();
      expect(
          find.text('Pendiente visible: ${fmtMonto(12.5)} USD'),
          findsOneWidget);
      final campo = tester.widget<TextField>(find.byType(TextField));
      expect(campo.controller?.text, '12.50',
          reason: 'confirmar sin editar registra 12.50, '
              'no 13: ni anticipada falsa ni resto suelto');
    });

    testWidgets('el diálogo de anulación rotula la moneda de la fila',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: DialogoAnularRecogida(
            nombre: 'Duany',
            monto: 100,
            fecha: '2026-11-21',
            moneda: 'USD',
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('Recogida: ${fmtMonto(100)} USD'),
          findsOneWidget);
    });
  });
}
