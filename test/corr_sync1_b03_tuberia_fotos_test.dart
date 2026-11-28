/// SYNC-1 B-03 (auditoría Neon 4): mecánica confirmada de
/// la tubería de fotos. Cinco sub-patas:
///  1. _subirUna resolvía AMBOS ids siempre (la foto de un
///     cliente pagaba la consulta de suplemento en cada
///     intento): guarda única — sabido un id, el otro no
///     puede existir. (Contrato: escenificar el conteo de
///     consultas exige el motor contra servidor; la guarda
///     es estructural y se fija aquí.)
///  2. procesarCola resolvía ids en B-17 y en FOTO-IMPL-3
///     y los DESCARTABA (_subirUna re-resolvía entero):
///     ahora se persisten en la fila y en el mapa. (Contrato,
///     mismo motivo.)
///  3. _hayRed creaba un HttpClient nuevo por lote aunque
///     el llamador fuera el propio _doPush, que acababa de
///     hablar con el servidor: procesarCola gana
///     redYaVerificada y _doPush la pasa. (Conductual:
///     con la red caída de mentira, el drenado por defecto
///     se detiene en la sonda y el declarado-verificado
///     completa la fila sin tocar la red.)
///  4. El sondeo de confirmación de FOTO-IMPL-3 esperaba
///     2+3 s SINCRONO dentro de _doPush, reteniendo el
///     candado: ahora se arma diferido (2 s/5 s) y corre
///     por _conLock sin Diario, como los barridos de A-02.
///     (Conductual contra el doble vía la costura.)
///  5. Al confirmarse 'aplicada' una op crear_cliente /
///     crear_suplemento, sus fotos dormidas en diferimiento
///     se despiertan en el acto (despertarFotosDeOp).
///     (Conductual en BD pura.)
/// El cambio de protocolo ≤128 KB queda como propuesta
/// documentada en el informe (oleada SYNC tras medición).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/fotos_cola.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// --- Red falsa conmutable para _hayRed (HEAD) ---

bool _redOk = true;

class _RespRed extends Fake implements HttpClientResponse {
  @override
  int get statusCode => 200;
}

class _ReqRed extends Fake implements HttpClientRequest {
  @override
  Future<HttpClientResponse> close() async => _RespRed();
}

class _ClienteRed extends Fake implements HttpClient {
  @override
  set connectionTimeout(Duration? _) {}

  @override
  Future<HttpClientRequest> headUrl(Uri url) async {
    if (!_redOk) {
      throw const SocketException('sin ruta (red falsa caída)');
    }
    return _ReqRed();
  }

  @override
  void close({bool force = false}) {}
}

class _OverridesRed extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _ClienteRed();
}

// --- Arnés BD pura (el de SP-01 / corr A-03) ---

Future<Database> _preparar() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  await LocalDb.resetParaTest();
  for (final sufijo in ['', '-wal', '-shm']) {
    try {
      await File('$dbPath$sufijo').delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  return LocalDb.instance.db;
}

Future<void> _sembrarDisplayCompletable(
  Database db,
  Directory dir, {
  required String opUuid,
  required int clienteId,
}) async {
  final archivo = File('${dir.path}/$opUuid-display.webp');
  await archivo.writeAsBytes(List.filled(1024, 7));
  final ahora = isoHabana(ahoraHabana());
  await db.insert('fotos_cola', {
    'op_uuid': opUuid,
    'tipo': 'display',
    'cliente_id': clienteId,
    'ruta_local': archivo.path,
    'estado': 'pendiente',
    'intentos': 0,
    'creado_en': ahora,
    'actualizado_en': ahora,
    'storage_path': 'clientes/$clienteId/${opUuid}_display.webp',
  });
  await db.insert('clientes', {
    'id': clienteId,
    'data': jsonEncode({'nombre': 'Cliente B03'}),
    'sync_seq': 1,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('B-03 · BD pura (patas 3 y 5)', () {
    late Directory docs;

    setUpAll(() async {
      docs = await Directory.systemTemp.createTemp('b03_docs');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (call) async => docs.path);
      HttpOverrides.global = _OverridesRed();
    });

    tearDownAll(() async {
      HttpOverrides.global = null;
      try {
        await docs.delete(recursive: true);
      } catch (_) {}
    });

    setUp(() {
      _redOk = true;
    });

    test('pata 3: sin red declarada, la sonda detiene el '
        'drenado; con redYaVerificada la fila completa sin '
        'sonda', () async {
      final db = await _preparar();
      await _sembrarDisplayCompletable(db, docs,
          opUuid: 'b03-op-red', clienteId: 240);
      _redOk = false; // la sonda HEAD cae: no hay red

      final n0 = await FotosColaService.instance
          .procesarCola()
          .timeout(const Duration(seconds: 60));
      expect(n0, 0,
          reason: 'con la sonda caída el drenado se detiene '
              '(la fila espera al próximo ciclo)');
      var filas = await db.query('fotos_cola',
          where: 'op_uuid = ?', whereArgs: ['b03-op-red']);
      expect(filas.first['estado'], 'pendiente');

      // La MISMA red caída, pero el llamador (el push que
      // acaba de hablar con el servidor) declara la red
      // verificada: la sonda ni se intenta y la fila
      // completa por su vía local.
      final n1 = await FotosColaService.instance
          .procesarCola(redYaVerificada: true)
          .timeout(const Duration(seconds: 60));
      expect(n1, 1,
          reason: 'con redYaVerificada el drenado no paga '
              'la sonda y completa la fila');
      filas = await db.query('fotos_cola',
          where: 'op_uuid = ?', whereArgs: ['b03-op-red']);
      expect(filas.first['estado'], 'completada');
    });

    test('pata 5: despertarFotosDeOp limpia el diferimiento '
        'de las fotos de la op y solo de ellas', () async {
      final db = await _preparar();
      final ahora = isoHabana(ahoraHabana());
      final futuro =
          isoHabana(ahoraHabana().add(const Duration(hours: 2)));
      Future<void> sembrar(String opUuid, String? proximo) async {
        final archivo = File('${docs.path}/$opUuid-display.webp');
        await archivo.writeAsBytes(List.filled(64, 3));
        await db.insert('fotos_cola', {
          'op_uuid': opUuid,
          'tipo': 'display',
          'ruta_local': archivo.path,
          'estado': 'pendiente',
          'intentos': 1,
          'creado_en': ahora,
          'actualizado_en': ahora,
          'proximo_intento_en': proximo,
        });
      }

      await sembrar('b03-op-crear', futuro); // dormida: despierta
      await sembrar('b03-op-crear', null); // ya despierta: no cuenta
      await sembrar('b03-op-otra', futuro); // de otra op: intacta

      final n = await FotosColaService.instance
          .despertarFotosDeOp('b03-op-crear');
      expect(n, 1,
          reason: 'solo la fila dormida de ESTA op despierta');

      final filas = await db.query('fotos_cola',
          columns: ['op_uuid', 'proximo_intento_en'],
          orderBy: 'op_uuid');
      final porOp = <String, List<Object?>>{};
      for (final f in filas) {
        porOp
            .putIfAbsent('${f['op_uuid']}', () => [])
            .add(f['proximo_intento_en']);
      }
      expect(porOp['b03-op-crear'], [null, null],
          reason: 'ambas filas de la op quedaron reclamables '
              'en el acto, sin esperar al diferimiento');
      expect(porOp['b03-op-otra'], [futuro],
          reason: 'la foto de otra op sigue dormida');
    });
  });

  group('B-03 pata 4 · sondeo diferido contra el doble', () {
    final servidor = _ServidorSondeo();
    final engine = SyncEngine.instance;

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado = 'test_corr_sync1_b03.db';
      await servidor.arrancar();
      HttpOverrides.global = _RedirigirSondeo(servidor.puerto);
      await Supabase.initialize(
          url: AppConfig.supabaseUrl,
          publishableKey: 'dummy',
          authOptions:
              const FlutterAuthClientOptions(autoRefreshToken: false));
      await Supabase.instance.client.auth.signInWithPassword(
        email: 'jctr0602@ironbody.gym',
        password: 'clave-falsa-de-test',
      );
      expect(AuthService().loggedIn, isTrue);
    });

    tearDownAll(() async {
      await servidor.cerrar();
      HttpOverrides.global = null;
      LocalDb.nombreArchivoDbForzado = null;
    });

    setUp(() async {
      engine.cancelarBarridosDiferidosParaTest();
      final dir = await getDatabasesPath();
      for (final suf in ['', '-wal', '-shm']) {
        try {
          await File(p.join(dir, 'test_corr_sync1_b03.db$suf'))
              .delete();
        } catch (_) {}
      }
      await LocalDb.resetParaTest();
      await LocalDb.instance.db;
      servidor.llamadasBatch = 0;
    });

    tearDown(() {
      engine.corriendoParaTest = false;
      engine.cancelarBarridosDiferidosParaTest();
    });

    Future<void> sembrarFotoEnviada(String uuid) async {
      final db = await LocalDb.instance.db;
      await db.insert('ops_queue', {
        'op_uuid': uuid,
        'tipo': 'foto',
        'payload': jsonEncode({'cliente_id': 7}),
        'estado': 'enviada',
        'creada_ts': '2026-11-28T08:00:00-05:00',
      });
    }

    Future<String?> estadoOp(String uuid) async {
      final db = await LocalDb.instance.db;
      final filas = await db.query('ops_queue',
          columns: ['estado'],
          where: 'op_uuid = ?',
          whereArgs: [uuid]);
      return filas.isEmpty ? null : '${filas.first['estado']}';
    }

    test('la sonda diferida confirma la op de foto sin '
        'ningún ciclo de por medio', () async {
      await sembrarFotoEnviada('b03-foto-1');
      engine.armarSondeoFotoDiferidoParaTest(
          primero: const Duration(milliseconds: 60),
          segundo: const Duration(milliseconds: 250));
      // Dar tiempo a que disparen las dos sondas.
      await Future<void>.delayed(
          const Duration(milliseconds: 1500));
      expect(await estadoOp('b03-foto-1'), 'aplicada',
          reason: 'la sonda diferida aplicó el estado del '
              'servidor por su vía con candado');
      expect(servidor.llamadasBatch, greaterThanOrEqualTo(1));
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('con un ciclo en curso la sonda NO corre (ese '
        'ciclo confirma por su cauce)', () async {
      await sembrarFotoEnviada('b03-foto-2');
      engine.corriendoParaTest = true;
      engine.armarSondeoFotoDiferidoParaTest(
          primero: const Duration(milliseconds: 60),
          segundo: const Duration(milliseconds: 250));
      await Future<void>.delayed(
          const Duration(milliseconds: 1500));
      expect(await estadoOp('b03-foto-2'), 'enviada',
          reason: 'la sonda se saltó su disparo: el candado '
              'estaba tomado por un ciclo');
      expect(servidor.llamadasBatch, 0,
          reason: 'ni una consulta de estados salió');
    }, timeout: const Timeout(Duration(seconds: 120)));
  });

  group('B-03 · contrato de fuente', () {
    final fotos = File('lib/fotos_cola.dart').readAsStringSync();
    final sync = File('lib/sync.dart').readAsStringSync();

    test('pata 1: _subirUna resuelve bajo guarda única', () {
      final i = fotos.indexOf('Future<String?> _subirUna(');
      expect(i, isNonNegative);
      final cuerpo = fotos.substring(i, i + 3200);
      expect(
          cuerpo,
          contains(
              'if (clienteId == null && suplementoId == null) {'));
      final iCliente = cuerpo.indexOf('clienteDeOp(opUuid)');
      final iSupl = cuerpo.indexOf('suplementoDeOp(opUuid)');
      expect(iCliente, isNonNegative);
      expect(iSupl, greaterThan(iCliente));
      expect(cuerpo, contains('if (clienteId == null) {'),
          reason: 'el suplemento solo se consulta si el '
              'cliente no resolvió');
    });

    test('pata 2: las resoluciones de procesarCola se '
        'persisten en la fila', () {
      final persistencias = 'SYNC-1 B-03'.allMatches(fotos).length;
      expect(persistencias, greaterThanOrEqualTo(4),
          reason: 'las notas B-03 de persistencia (B-17, '
              'FOTO-IMPL-3, _subirUna y despertar) deben '
              'seguir presentes');
      expect(
          fotos,
          contains("'cliente_id': rc.id ?? f['cliente_id']"));
      expect(
          fotos,
          contains("'cliente_id': rcA.id ?? f['cliente_id']"));
    });

    test('pata 3: _doPush pasa redYaVerificada: true', () {
      expect(sync, contains('redYaVerificada: true'));
      expect(fotos, contains('bool redYaVerificada = false'));
      expect(fotos, contains('var redVerificada = redYaVerificada;'));
    });

    test('pata 4: _doPush ya no espera el sondeo en línea',
        () {
      expect(sync, contains('_armarSondeoFotoDiferido();'));
      final i = sync.indexOf('Future<void> _sondeoFotoDiferido()');
      expect(i, isNonNegative);
      final cuerpo = sync.substring(i, i + 700);
      expect(cuerpo, contains('_conLock('));
      expect(cuerpo, contains('registrarEnDiario: false'));
      expect(cuerpo, contains('_syncOpStatus()'));
    });

    test('pata 5: la confirmación de crear_* despierta las '
        'fotos desde _aplicarEstadoServidor', () {
      final i = sync.indexOf('Future<bool> _aplicarEstadoServidor(');
      expect(i, isNonNegative);
      final cuerpo = sync.substring(i, i + 12000);
      expect(cuerpo, contains("tipoOpConfirmada == 'crear_cliente'"));
      expect(cuerpo, contains("'crear_suplemento'"));
      expect(cuerpo, contains('despertarFotosDeOp(uuid)'));
    });
  });
}

/// Doble para la pata 4: auth sana + la RPC de estados en
/// lote confirma la op de foto como 'aplicada'.
class _ServidorSondeo {
  HttpServer? _srv;
  int llamadasBatch = 0;

  int get puerto => _srv!.port;

  Future<void> arrancar() async {
    _srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _srv!.listen(_atender);
  }

  Future<void> cerrar() async => _srv?.close(force: true);

  void _responder(HttpRequest req, int status, Object? cuerpo) {
    req.response.statusCode = status;
    req.response.headers.contentType = ContentType.json;
    req.response.write(cuerpo is String ? cuerpo : jsonEncode(cuerpo));
    req.response.close();
  }

  String _jwt() {
    String b64(String s) =>
        base64Url.encode(utf8.encode(s)).replaceAll('=', '');
    final exp =
        (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
    return '${b64('{"alg":"HS256","typ":"JWT"}')}'
        '.${b64('{"exp":$exp,"sub":"uuid-dueno",'
            '"email":"jctr0602@ironbody.gym","aud":"authenticated",'
            '"app_metadata":{"telegram_id":0}}')}'
        '.firma';
  }

  Map<String, dynamic> _auth() => {
        'access_token': _jwt(),
        'token_type': 'bearer',
        'expires_in': 3600,
        'refresh_token': 'refresh-falso',
        'user': {
          'id': 'uuid-dueno',
          'email': 'jctr0602@ironbody.gym',
          'aud': 'authenticated',
          'app_metadata': {'telegram_id': 0},
          'user_metadata': <String, dynamic>{},
        },
      };

  Future<void> _atender(HttpRequest req) async {
    final path = req.uri.path;
    final cuerpoTxt = await utf8.decoder.bind(req).join();
    try {
      if (path == '/auth/v1/token') {
        return _responder(req, 200, _auth());
      }
      if (req.method == 'POST' &&
          path == '/rest/v1/rpc/op_aplicada_con_resultado_batch') {
        llamadasBatch++;
        final pedido = jsonDecode(cuerpoTxt) as Map;
        final uuids =
            (pedido['p_uuids'] as List).map((e) => '$e').toList();
        return _responder(req, 200, [
          for (final u in uuids)
            {'op_uuid': u, 'estado': 'aplicada', 'resultado': null},
        ]);
      }
      if (req.method == 'GET' && path == '/rest/v1/sync_estado') {
        return _responder(req, 200, [
          {
            'id': 1,
            'server_seq': 10,
            'ajustes': <String, dynamic>{},
            'usuarios': <dynamic>[],
            'actividad': <dynamic>[],
          }
        ]);
      }
      if (req.method == 'GET') return _responder(req, 200, '[]');
      if (req.method == 'POST') return _responder(req, 201, '[]');
      return _responder(req, 204, '');
    } catch (e) {
      return _responder(req, 500, {'error': '$e'});
    }
  }
}

class _RedirigirSondeo extends HttpOverrides {
  final int puerto;
  _RedirigirSondeo(this.puerto);
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    HttpOverrides.global = null;
    try {
      return _ClienteSondeo(HttpClient(context: context), puerto);
    } finally {
      HttpOverrides.global = this;
    }
  }
}

class _ClienteSondeo implements HttpClient {
  final HttpClient _interno;
  final int _puerto;
  _ClienteSondeo(this._interno, this._puerto);

  static const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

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
