/// Jornada 1.37 · carril D — DOBLE en proceso compartido por
/// el Yunque Cruzado y el Yunque de Sincronización.
///
/// Reproduce el contrato PostgREST que el motor consume,
/// con la MISMA semántica del arnés de Y5
/// (`actualizacion_135_convergencia_test.dart`): auth,
/// sync_estado, tablas espejo `sync_*`, push a `sync_ops`,
/// confirmación por la RPC `op_aplicada_con_resultado_batch`
/// y huella a `sync_dispositivos`.
///
/// ALCANCE EXACTO del doble (lo que NO hace, declarado):
/// no ejecuta la lógica de negocio del servidor real — un
/// POST a `sync_ops` NO transforma la op en la fila
/// publicada de `sync_clientes`/`sync_entregas_efectivo`
/// (eso lo hace el servidor Python/Supabase, fuera de este
/// repo y de este doble). El doble SÍ: recibe y conserva las
/// ops con su payload íntegro, deduplica por `op_uuid`
/// (registro de aplicaciones: la misma op POSTeada dos
/// veces cuenta UNA aplicación, como el servidor real),
/// confirma por la RPC en lote lo que ya recibió, y sirve
/// las filas `sync_*` que el test siembre como «publicadas».
library;

import 'dart:convert';
import 'dart:io';

class DobleJ137 {
  HttpServer? _srv;

  /// Ops recibidas por POST (uuid → fila tal como llegó).
  final Map<String, Map<String, dynamic>> opsRecibidas = {};

  /// Aplicaciones EFECTIVAS por uuid: solo sube la primera
  /// vez que el doble ve el uuid (dedup del servidor).
  final Map<String, int> aplicaciones = {};

  /// POSTs recibidos por uuid (incluye re-POSTs).
  final Map<String, int> postsPorUuid = {};

  /// Filas «publicadas» que el doble sirve en el pull,
  /// por tabla `sync_*`.
  final Map<String, List<Map<String, dynamic>>> filas = {};

  Map<String, dynamic>? huella;

  /// server_seq que anuncia `sync_estado`.
  int seq = 100;

  /// Interruptores de fallo simulado.
  bool failPostOps = false;
  bool failGetOps = false;
  bool failRpcBatch = false;

  int get puerto => _srv!.port;

  Future<void> arrancar() async {
    _srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _srv!.listen(_atender);
  }

  Future<void> cerrar() async => _srv?.close(force: true);

  /// Siembra el hecho «el servidor YA aplicó esta op» sin
  /// pasar por un POST de esta corrida (la confirmación se
  /// perdió en el teléfono: el caso ASYNC-01).
  void sembrarAplicadaEnServidor(Map<String, dynamic> filaOp) {
    final uuid = '${filaOp['op_uuid']}';
    opsRecibidas[uuid] = filaOp;
    aplicaciones[uuid] = 1;
  }

  void _responder(HttpRequest req, int status, Object? cuerpo) {
    try {
      req.response.statusCode = status;
      req.response.headers.contentType = ContentType.json;
      req.response.write(cuerpo is String ? cuerpo : jsonEncode(cuerpo));
      req.response.close();
    } catch (_) {}
  }

  Map<String, dynamic> _auth() => {
        'access_token': 'token-falso',
        'token_type': 'bearer',
        'expires_in': 3600,
        'refresh_token': 'refresh-falso',
        'user': {
          'id': 'uuid-dueno',
          'aud': 'authenticated',
          'role': 'authenticated',
          'email': 'jctr0602@ironbody.gym',
          // La cuenta real del dueño lleva rol admin y su
          // telegram_id en app_metadata (ver jornada_ayudas):
          // sin el rol, las tablas solo-dueño (p. ej.
          // cliente_congelaciones) ni siquiera entran en el
          // pull y el cruzado no ejercita su pierna.
          'app_metadata': {
            'provider': 'email',
            'rol': 'admin',
            'telegram_id': 735772141,
          },
          'user_metadata': {},
          'created_at': '2026-01-01T00:00:00Z',
        },
      };

  Future<void> _atender(HttpRequest req) async {
    final path = req.uri.path;
    final q = req.uri.queryParameters;
    if (req.method == 'HEAD') {
      req.response.statusCode = 200;
      await req.response.close();
      return;
    }
    final cuerpo = await utf8.decoder.bind(req).join();
    try {
      if (path == '/auth/v1/token') {
        return _responder(req, 200, _auth());
      }
      if (req.method == 'GET' && path == '/rest/v1/sync_estado') {
        final select = q['select'] ?? '';
        if (select.contains('actividad_serie')) {
          return _responder(req, 200, [
            {'actividad_serie': <dynamic>[]}
          ]);
        }
        if (select.contains('conteos_espejo')) {
          return _responder(req, 200, [
            {'conteos_espejo': <String, dynamic>{}}
          ]);
        }
        return _responder(req, 200, [
          {
            'id': 1,
            'server_seq': seq,
            'ajustes': <String, dynamic>{},
            'usuarios': <dynamic>[],
            'actividad': <dynamic>[],
          }
        ]);
      }
      if (req.method == 'GET' && path == '/rest/v1/sync_ops') {
        if (failGetOps) {
          return _responder(req, 500, {'message': 'fallo simulado GET ops'});
        }
        final filtro = q['op_uuid'] ?? '';
        final uuids = <String>[];
        if (filtro.startsWith('eq.')) uuids.add(filtro.substring(3));
        if (filtro.startsWith('in.(')) {
          uuids.addAll(filtro
              .substring(4, filtro.length - 1)
              .split(',')
              .map((e) => e.replaceAll('"', '').trim()));
        }
        return _responder(req, 200, [
          for (final u in uuids)
            if (opsRecibidas.containsKey(u))
              {
                'op_uuid': u,
                'aplicada': true,
                'resultado': {'ok': true},
              }
        ]);
      }
      if (req.method == 'GET' && path.startsWith('/rest/v1/sync_')) {
        final tabla = path.split('/').last;
        var rows = List<Map<String, dynamic>>.from(filas[tabla] ?? const []);
        final gt = q['sync_seq'];
        if (gt != null && gt.startsWith('gt.')) {
          final n = int.tryParse(gt.substring(3)) ?? 0;
          rows = rows.where((r) => (r['sync_seq'] as int) > n).toList();
        }
        final limite = int.tryParse(q['limit'] ?? '');
        if (limite != null && rows.length > limite) {
          rows = rows.sublist(0, limite);
        }
        return _responder(req, 200, rows);
      }
      if (req.method == 'POST' && path == '/rest/v1/sync_ops') {
        if (failPostOps) {
          return _responder(req, 500, {'message': 'fallo simulado POST ops'});
        }
        final lista = jsonDecode(cuerpo) as List;
        for (final r in lista) {
          final fila = (r as Map).cast<String, dynamic>();
          final uuid = '${fila['op_uuid']}';
          postsPorUuid[uuid] = (postsPorUuid[uuid] ?? 0) + 1;
          if (!opsRecibidas.containsKey(uuid)) {
            aplicaciones[uuid] = (aplicaciones[uuid] ?? 0) + 1;
          }
          opsRecibidas[uuid] = fila;
        }
        return _responder(req, 201, '[]');
      }
      if (req.method == 'POST' &&
          path == '/rest/v1/rpc/op_aplicada_con_resultado_batch') {
        if (failRpcBatch) {
          return _responder(req, 500, {'message': 'fallo simulado RPC lote'});
        }
        final args = jsonDecode(cuerpo) as Map;
        final uuids = (args['p_uuids'] as List).cast<dynamic>();
        return _responder(req, 200, [
          for (final u in uuids)
            if (opsRecibidas.containsKey('$u'))
              {
                'op_uuid': '$u',
                'estado': 'aplicada',
                'resultado': {'ok': true},
                'error': null,
              }
        ]);
      }
      if (req.method == 'POST' && path == '/rest/v1/sync_dispositivos') {
        final dec = jsonDecode(cuerpo);
        huella = dec is List
            ? (dec.first as Map).cast<String, dynamic>()
            : (dec as Map).cast<String, dynamic>();
        return _responder(req, 201, '');
      }
      if (path == '/rest/v1/rpc/sync_manifiesto') {
        return _responder(req, 404, {'message': 'no implementada'});
      }
      if (req.method == 'GET') return _responder(req, 200, '[]');
      return _responder(req, 201, '[]');
    } catch (e) {
      return _responder(req, 500, {'error': '$e'});
    }
  }
}

const hostRealDoble = 'mjttljkfzntwnzgwjnkk.supabase.co';

/// Reescribe SOLO el host de Supabase al doble local
/// (mismo arnés que Y5 y recogida_anulacion_test).
class RedirigirDoble extends HttpOverrides {
  final int puerto;
  RedirigirDoble(this.puerto);
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    HttpOverrides.global = null;
    try {
      return ClienteRedirigidoDoble(HttpClient(context: context), puerto);
    } finally {
      HttpOverrides.global = this;
    }
  }
}

class ClienteRedirigidoDoble implements HttpClient {
  final HttpClient _interno;
  final int _puerto;
  ClienteRedirigidoDoble(this._interno, this._puerto);

  Uri _u(Uri u) => u.host == hostRealDoble
      ? u.replace(scheme: 'http', host: '127.0.0.1', port: _puerto)
      : u;
  String _h(String h) => h == hostRealDoble ? '127.0.0.1' : h;
  int _p(String h, int p) => h == hostRealDoble ? _puerto : p;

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
