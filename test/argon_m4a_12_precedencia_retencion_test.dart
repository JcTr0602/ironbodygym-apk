/// Argón M4A-12 (adjudicado, BAJA, 3 patas):
///
/// (a) Precedencia del estado explícito sobre el sobre en
/// normalizarFilaResultado: la regla HB01-04 (el sobre de
/// revisión manda) era incondicional y sobrescribía
/// incluso un 'rechazada' EXPLÍCITO del RPC. Discriminante
/// puro: fila {estado: 'rechazada', resultado con
/// necesita_revision} → 'rechazada' (sin corregir:
/// 'necesita_revision'). Controles: el fallback sin estado
/// (HB01-04) y la degradación P-1 quedan intactos.
///
/// (b) abortadoPorAuth/abortadoPorTransporte separados en
/// _uploadOps: sin costura pública (el récord solo lo
/// consume _doPush en el mismo archivo); verificado por
/// inspección y por la suite de push en el contraste.
///
/// (c) Los descartes POR CURSOR de _pullIncidencias*
/// (sin_fecha: el watermark avanza y la fila no vuelve)
/// ya no anotan retención: anotarRetencion guarda solo la
/// PRIMERA retenida de la pasada y un descarte robaba el
/// hueco a una retención real posterior (padre_ausente),
/// que perdía su reloj de caducidad/cuarentena.
/// Discriminante: página con [sin_fecha(seq 10),
/// huérfana(seq 11)] → la meta retencion_<tabla> debe
/// nombrar a la huérfana con motivo 'padre_ausente' (sin
/// corregir nombra a la descartada, motivo 'sin_fecha').
///
/// Servidor falso real (patrón de hbanco01_h03_drenado).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

final List<Map<String, dynamic>> _comentariosPayload = [
  {
    'id': 'com-m4a12-sin-fecha',
    'incidencia_id': 'inc-m4a12',
    'texto': 'Comentario sin fecha válida',
    'creado_por': 'Jc',
    'creado_en': null,
    'sync_seq': 10,
  },
  {
    'id': 'com-m4a12-huerfano',
    'incidencia_id': 'inc-ausente',
    'texto': 'Comentario cuyo padre no llegó',
    'creado_por': 'Jc',
    'creado_en': '2026-11-21T09:30:00-04:00',
    'sync_seq': 11,
  },
];

final List<Map<String, dynamic>> _fotosPayload = [
  {
    'id': 'foto-m4a12-sin-fecha',
    'incidencia_id': 'inc-m4a12',
    'storage_path': 'incidencias/inc-m4a12/a.jpg',
    'tipo': 'evidencia',
    'creado_en': null,
    'sync_seq': 10,
  },
  {
    'id': 'foto-m4a12-huerfana',
    'incidencia_id': 'inc-ausente',
    'storage_path': 'incidencias/inc-ausente/b.jpg',
    'tipo': 'evidencia',
    'creado_en': '2026-11-21T09:31:00-04:00',
    'sync_seq': 11,
  },
];

List<Map<String, dynamic>> _sobreGt(
    List<Map<String, dynamic>> filas, Uri uri) {
  final gtTxt = uri.queryParameters['sync_seq'] ?? '';
  final match = RegExp(r'gt\.(\d+)').firstMatch(gtTxt);
  final gt = match == null ? 0 : int.parse(match.group(1)!);
  return filas
      .where((f) => ((f['sync_seq'] as num?)?.toInt() ?? 0) > gt)
      .toList();
}

String _jwt(String sub, String email, Map<String, dynamic> appMeta) {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  final payload = jsonEncode({
    'exp': exp,
    'sub': sub,
    'email': email,
    'aud': 'authenticated',
    'role': 'authenticated',
    'app_metadata': appMeta,
    'user_metadata': <String, dynamic>{},
  });
  return '${b64('{"alg":"HS256","typ":"JWT"}')}.${b64(payload)}.firma';
}

Map<String, dynamic> _respuestaAuth(String email) {
  return {
    'access_token': _jwt('uuid-dueno', email,
        {'rol': 'admin', 'telegram_id': 735772141}),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-falso',
    'user': {
      'id': 'uuid-dueno',
      'email': email,
      'aud': 'authenticated',
      'app_metadata': {'rol': 'admin', 'telegram_id': 735772141},
      'user_metadata': <String, dynamic>{},
    },
  };
}

Future<HttpServer> _servidorFake() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final path = req.uri.path;
    final res = req.response;
    try {
      res.headers.contentType = ContentType.json;
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        final cuerpo = await utf8.decoder.bind(req).join();
        var email = 'jctr0602@ironbody.gym';
        try {
          final e = (jsonDecode(cuerpo) as Map)['email'] as String?;
          if (e != null && e.isNotEmpty) email = e;
        } catch (_) {}
        res.write(jsonEncode(_respuestaAuth(email)));
      } else if (path.endsWith('/sync_estado')) {
        res.write(jsonEncode([
          {'server_seq': 5000},
        ]));
      } else if (path.endsWith('/sync_incidencias_comentarios')) {
        res.write(jsonEncode(_sobreGt(_comentariosPayload, req.uri)));
      } else if (path.endsWith('/sync_incidencias_fotos')) {
        res.write(jsonEncode(_sobreGt(_fotosPayload, req.uri)));
      } else if (req.method == 'POST') {
        res.statusCode = 201;
        res.write('[]');
      } else if (req.method == 'GET') {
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
          Future<bool> Function(String host, int port, String scheme,
                  String? realm)?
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
  Future<HttpClientRequest> headUrl(Uri url) =>
      _interno.headUrl(_u(url));
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      _interno.patch(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _interno.patchUrl(_u(url));
}

Future<void> _sembrarPadre(Database db) async {
  await db.insert('incidencias_local', {
    'id': 'inc-m4a12',
    'tipo_id': '1',
    'descripcion': 'Padre presente M4A-12',
    'estado': 'pendiente',
    'version': 1,
    'sync_estado': 'synced',
    'creada_en': '2026-11-21T09:00:00-04:00',
    'actualizado_en': '2026-11-21T09:00:00-04:00',
  }, conflictAlgorithm: ConflictAlgorithm.ignore);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('M4A-12 (a): precedencia en normalizarFilaResultado', () {
    test('un rechazada EXPLÍCITO del RPC no lo sobrescribe '
        'el sobre de revisión', () {
      final r = normalizarFilaResultado({
        'estado': 'rechazada',
        'resultado': {'ok': false, 'necesita_revision': true},
        'error': null,
      });
      expect(r.estado, 'rechazada',
          reason: 'con ambos presentes y contradictorios, '
              'manda el estado explícito de la fila');
    });

    test('control HB01-04: el fallback SIN estado sigue '
        'mandando por el sobre', () {
      final r = normalizarFilaResultado({
        'aplicada': true,
        'resultado': {'ok': false, 'necesita_revision': true},
        'error': null,
      });
      expect(r.estado, 'necesita_revision',
          reason: 'la fila del GET no trae estado: el '
              'sobre sigue siendo la única palabra');
    });

    test('control P-1: aplicada con sobre ok=false sigue '
        'degradando a rechazada', () {
      final r = normalizarFilaResultado({
        'estado': 'aplicada',
        'resultado': {'ok': false},
        'error': null,
      });
      expect(r.estado, 'rechazada');
    });

    test('control: aplicada limpia queda aplicada', () {
      final r = normalizarFilaResultado({
        'estado': 'aplicada',
        'resultado': {'ok': true},
        'error': null,
      });
      expect(r.estado, 'aplicada');
    });
  });

  group('M4A-12 (c): el descarte por cursor no roba la '
      'retención', () {
    LocalDb.nombreArchivoDbForzado = 'test_m4a12.db';
    late HttpServer server;

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      server = await _servidorFake();
      HttpOverrides.global = _RedirigirSupabase(server.port);
      await Supabase.initialize(
          url: AppConfig.supabaseUrl, publishableKey: 'dummy');
      final clave = 'clave'.split('').reversed.join();
      await Supabase.instance.client.auth.signInWithPassword(
          email: 'jctr0602@ironbody.gym', password: clave);
    });

    tearDownAll(() async {
      await server.close(force: true);
      HttpOverrides.global = null;
      LocalDb.nombreArchivoDbForzado = null;
    });

    setUp(() async {
      await LocalDb.resetParaTest();
      final db = await LocalDb.instance.db;
      await db.delete('incidencias_comentarios');
      await db.delete('incidencias_fotos');
      await db.delete('incidencias_local');
      await db.delete('meta',
          where: 'k IN (?, ?, ?, ?)',
          whereArgs: [
            'retencion_incidencias_comentarios',
            'retencion_incidencias_fotos',
            'wm_incidencias_comentarios',
            'wm_incidencias_fotos',
          ]);
      await _sembrarPadre(db);
    });

    test('comentarios: la retención registrada es la '
        'huérfana, no la descartada sin fecha', () async {
      await SyncEngine.instance.pull();

      final cruda = await LocalDb.instance
          .getMeta('retencion_incidencias_comentarios');
      expect(cruda, isNotNull,
          reason: 'la pasada retuvo a la huérfana: su '
              'registro debe existir');
      final reg = jsonDecode(cruda!) as Map<String, dynamic>;
      expect(reg['id'], 'com-m4a12-huerfano',
          reason: 'sin corregir, el descarte sin_fecha '
              '(seq 10) robaba el hueco y la huérfana '
              '(seq 11) perdía su reloj de cuarentena');
      expect(reg['motivo'], 'padre_ausente');
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('fotos: la retención registrada es la huérfana, '
        'no la descartada sin fecha', () async {
      await SyncEngine.instance.pull();

      final cruda = await LocalDb.instance
          .getMeta('retencion_incidencias_fotos');
      expect(cruda, isNotNull);
      final reg = jsonDecode(cruda!) as Map<String, dynamic>;
      expect(reg['id'], 'foto-m4a12-huerfana');
      expect(reg['motivo'], 'padre_ausente');
    }, timeout: const Timeout(Duration(seconds: 120)));
  });
}
