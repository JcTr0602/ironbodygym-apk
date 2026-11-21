/// 1.38 · ARGON-137 (dinero/recogida) — A1, A2 y M3.
///
/// A1 (ALTA): la recogida EXACTA aplicada (el servidor ya
/// marcó sus ids entregados) dejaba contribución 0 y el
/// entrenador desaparecía de «Pendiente a recoger» con su
/// «Anular recogida» dentro: inanulable desde la UI.
///
/// A2 (ALTA): «Confirmar entrega» de Mi Caja no tenía la
/// guarda H11: con recogida anticipada viva marcaba los
/// pagos sin consumir el resto del libro → crédito
/// fantasma en «Recogido sin aplicar».
///
/// M3 (MEDIA): cancelar/rechazar una anulación antes del
/// primer pull borraba localmente una recogida viva (el
/// espejo aún no la tenía): se reconstruye del payload de
/// su op de registro.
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
import 'package:ironbody_gym/ui/pendiente.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _tid = 111;
const _dueno = 735772141;

String _jwtFalso() {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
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
            'app_metadata': {'telegram_id': _dueno},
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
  Future<HttpClientRequest> headUrl(Uri url) => _interno.headUrl(_u(url));
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      _interno.patch(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _interno.patchUrl(_u(url));
}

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
    'adelantos',
  ]) {
    try {
      await db.delete(t);
    } catch (_) {}
  }
  await db.delete('meta', where: 'k = ?', whereArgs: ['usuarios_apk']);
}

Future<void> _sembrarPagoEntregado({
  required int id,
  required double monto,
}) async {
  final db = await LocalDb.instance.db;
  await db.insert('pagos', {
    'id': id,
    'data': jsonEncode({
      'id': id,
      'monto': monto,
      'metodo': 'efectivo',
      'entregado': 1,
      'fecha': '2026-11-19',
      'telegram_user_id': _tid,
    }),
    'sync_seq': id,
    'fecha': '2026-11-19',
    'cliente_id': 7,
    'telegram_user_id': _tid,
    'metodo': 'efectivo',
  });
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

  group('A1 · filaRecogidaExactaAplicada (puro)', () {
    Map<String, dynamic> fila({
      double monto = 3000,
      double resto = 0,
      String? opIds = '{"pagos":[501,502],"pagos_diarios":[],'
          '"ventas_suplementos":[],"servicio_ventas":[]}',
    }) =>
        {
          'monto_entregado': monto,
          'resto_sin_ids': resto,
          if (opIds != null) 'op_ids_json': opIds,
        };

    test('exacta aplicada, sin liquidar: true', () {
      expect(filaRecogidaExactaAplicada(fila(), liquidados: {}),
          isTrue);
    });

    test('todos sus ids liquidados por un cierre: false', () {
      expect(
          filaRecogidaExactaAplicada(fila(),
              liquidados: {'pagos:501', 'pagos:502'}),
          isFalse,
          reason: 'consumida por un cierre: el servidor '
              'rechazaría la anulación');
    });

    test('liquidada solo en parte: true', () {
      expect(
          filaRecogidaExactaAplicada(fila(),
              liquidados: {'pagos:501'}),
          isTrue);
    });

    test('anticipada con resto vivo: false (ya tiene tarjeta)', () {
      expect(
          filaRecogidaExactaAplicada(fila(resto: 2000),
              liquidados: {}),
          isFalse);
    });

    test('anulada (listas vacías, resto 0): false', () {
      expect(
          filaRecogidaExactaAplicada(
              fila(
                  opIds: '{"pagos":[],"pagos_diarios":[],'
                      '"ventas_suplementos":[],"servicio_ventas":[]}'),
              liquidados: {}),
          isFalse);
    });

    test('legado sin op_ids: false', () {
      expect(
          filaRecogidaExactaAplicada(fila(opIds: null),
              liquidados: {}),
          isFalse);
    });
  });

  group('dinero · BD y pantalla', () {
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
      await server.close(force: true);
      HttpOverrides.global = null;
    });

    test('A2 · la guarda bloquea con anticipada viva y no '
        'con la exacta aplicada', () async {
      await _limpiar();
      final db = await LocalDb.instance.db;
      // Sin nada: no bloquea.
      var b = await bloqueoConfirmarEntregaDirecta(_tid);
      expect(b.bloqueado, isFalse);
      // Anticipada viva (resto 3000): bloquea.
      await db.insert('entregas_efectivo', {
        'op_uuid': 'argon-a2-anticipada',
        'entrenador_telegram_id': _tid,
        'monto_entregado': 5000,
        'fecha_habana': '2026-11-19',
        'autor_dueno_id': _dueno,
        'creada_ts': '2026-11-19T10:00:00',
        'op_ids_json': '{"pagos":[501],"pagos_diarios":[],'
            '"ventas_suplementos":[],"servicio_ventas":[]}',
        'resto_sin_ids': 3000,
      });
      b = await bloqueoConfirmarEntregaDirecta(_tid);
      expect(b.bloqueado, isTrue);
      expect(b.porAdelantos, isFalse);
      // Exacta aplicada (resto 0): ya no bloquea — no hay
      // resto que el Arqueo tenga que consumir.
      await db.update('entregas_efectivo',
          {'resto_sin_ids': 0},
          where: 'op_uuid = ?',
          whereArgs: ['argon-a2-anticipada']);
      b = await bloqueoConfirmarEntregaDirecta(_tid);
      expect(b.bloqueado, isFalse);
    });

    test('M3 · restaurar sin espejo reconstruye de la op de '
        'registro viva; con el registro rechazado, borra',
        () async {
      await _limpiar();
      final db = await LocalDb.instance.db;
      final payload = payloadLiquidarEntrega(
        entrenadorTelegramId: _tid,
        montoEntregado: 3000,
        fechaHoraHabana: '2026-11-19T10:00:00-05:00',
        autorDuenoId: _dueno,
        opIds: const {
          'pagos': [501],
          'pagos_diarios': [],
          'ventas_suplementos': [],
          'servicio_ventas': [],
        },
        restoSinIds: 0,
      );
      await db.insert('ops_queue', {
        'op_uuid': 'argon-m3-reg',
        'tipo': kTipoOpLiquidarEntrega,
        'payload': jsonEncode(payload),
        'estado': 'aplicada',
        'creada_ts': '2026-11-19T10:00:00-05:00',
      });
      // La fila local quedó en forma ANULADA (la anulación
      // se escribió optimista) y el espejo aún no la trae.
      await db.insert('entregas_efectivo', {
        'op_uuid': 'argon-m3-reg',
        'entrenador_telegram_id': _tid,
        'monto_entregado': 3000,
        'fecha_habana': '2026-11-19',
        'autor_dueno_id': _dueno,
        'creada_ts': '2026-11-19T10:00:00-05:00',
        'op_ids_json': '{"pagos":[],"pagos_diarios":[],'
            '"ventas_suplementos":[],"servicio_ventas":[]}',
        'resto_sin_ids': 0,
      });
      await LocalDb.instance
          .restaurarEntregaEfectivoDesdeEspejo('argon-m3-reg');
      var filas = await db.query('entregas_efectivo',
          where: 'op_uuid = ?', whereArgs: ['argon-m3-reg']);
      expect(filas, hasLength(1),
          reason: 'M3: la recogida viva no se borra');
      final ids = idsDeFilaEntregaC1(filas.single);
      expect(ids?['pagos'], [501],
          reason: 'la fila se reconstruyó del payload del '
              'registro, con sus ids');
      expect(entregaC1Anulable(filas.single), isTrue);

      // Con el registro RECHAZADO, la recogida sí murió:
      // la restauración borra.
      await db.update('ops_queue', {'estado': 'rechazada'},
          where: 'op_uuid = ?', whereArgs: ['argon-m3-reg']);
      await LocalDb.instance
          .restaurarEntregaEfectivoDesdeEspejo('argon-m3-reg');
      filas = await db.query('entregas_efectivo',
          where: 'op_uuid = ?', whereArgs: ['argon-m3-reg']);
      expect(filas, isEmpty);
    });

    testWidgets(
        'A1 · la tarjeta del entrenador con la exacta '
        'aplicada SOBREVIVE y ofrece «Anular recogida»',
        (tester) async {
      await tester.runAsync(() async {
        await _limpiar();
        final db = LocalDb.instance;
        await db.setMeta(
          'usuarios_apk',
          jsonEncode([
            {
              'telegram_id': _tid,
              'nombre': 'Entrenador Uno',
              'username': 'uno'
            },
          ]),
        );
        // El pago ya bajó marcado entregado por el
        // servidor (la recogida se aplicó entera).
        await _sembrarPagoEntregado(id: 501, monto: 3000);
        final d = await db.db;
        await d.insert('entregas_efectivo', {
          'op_uuid': 'argon-a1-exacta',
          'entrenador_telegram_id': _tid,
          'monto_entregado': 3000,
          'fecha_habana': '2026-11-19',
          'autor_dueno_id': _dueno,
          'creada_ts': '2026-11-19T10:00:00',
          'op_ids_json': '{"pagos":[501],"pagos_diarios":[],'
              '"ventas_suplementos":[],"servicio_ventas":[]}',
          'resto_sin_ids': 0,
        });
        // Las precondiciones del estado post-sync:
        expect(await contribucionLibroC1(_tid), 0);
        expect(await tieneRecogidaExactaAplicada(_tid), isTrue);
      });
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await tester
            .pumpWidget(const MaterialApp(home: PendienteScreen()));
      });
      await _pumpReal(tester, vueltas: 12);
      await _esperarTexto(tester, 'Entrenador Uno');
      expect(find.text('Entrenador Uno'), findsOneWidget,
          reason: 'A1: con la exacta aplicada el entrenador '
              'no desaparece de Pendiente a recoger');
      expect(find.text('Recogida aplicada · sin pendiente'),
          findsOneWidget);
      await tester.tap(find.text('Entrenador Uno').first);
      await _pumpReal(tester, vueltas: 6);
      await _esperarTexto(tester, 'Recogidas');
      expect(find.text('Recogidas'), findsOneWidget);
      expect(find.text('Anular recogida'), findsOneWidget,
          reason: 'la anulación vuelve a ser alcanzable');
    });
  });
}
