/// Fluidez F-G4 (adjudicación Hydrogen de superficies §3) —
/// la comparación canónica del eco de filas propias.
///
/// La detección de «sin cambio» comparaba la cadena cruda:
/// el eco de la propia escritura (otro orden de claves,
/// marcas efímeras locales, 2000.0 contra 2000) salía como
/// «cambio», se reescribía entero (con FTS y columnas
/// derivadas) y la UI repintaba: el doble salto tras cobrar.
///
/// Lo adjudicado y probado aquí:
///  - tercer estado EQUIVALENTE en verificarCambioMirror /
///    verificarCambiosMirror (jamás reutilizar cambio=false
///    a secas): eco de inscripción propia ⇒ equivalente;
///  - un valor de negocio distinto NUNCA es equivalente:
///    pagado_hasta recalculado por el servidor ⇒ cambio;
///  - `anulado` NO se descarta (es estado de negocio de
///    F-18): local con anulado y servidor sin él ⇒ cambio;
///  - normalización de tipos: 2000.0 == 2000, true == 1;
///  - upsertMirror / upsertMirrorTexto ante el eco: no
///    reescriben la fila (las marcas locales quedan para
///    sus lectores) y solo reponen el sync_seq;
///  - de punta a punta por el pull REAL: la fila optimista
///    nacida con seq 0 recibe su seq DENTRO del commit de
///    la página y el manifiesto (seqsFilasMirror) queda de
///    acuerdo — sin reponerlo, la fila sería invisible
///    para manifiesto y purgas para siempre.
/// La supresión del eco en el servidor (T2) es otra pieza
/// (1.40): esta no ahorra red, ahorra la re-aplicación.
///
/// Arnés: primitivas con el de sync_pasos1_2 (FFI); el
/// vector de motor con el de actualizacion_135 (servidor
/// falso en proceso + HttpClient redirigido).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _limpiar() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  await db.delete('clientes');
  await db.delete('suplementos');
  await db.delete('pagos');
  await db.delete('turnos_cierre');
}

/// La fila de clientes TAL COMO nace localmente al
/// inscribir: orden de inserción de Dart y las dos marcas
/// efímeras que el servidor nunca publica.
Map<String, dynamic> _clienteLocalEco() => {
      'id': 77,
      'nombre': 'Eco Propio',
      'telefono': '53777777',
      'estado': 'activo',
      'cuenta_casa': 0,
      'pagado_hasta': '2027-01-15',
      'ultimo_pago_op_uuid': 'op-eco-77',
      'foto_local': 'clientes/77/foto_display.webp',
    };

/// El eco del servidor: mismos valores de negocio, orden
/// de jsonb y SIN las marcas locales.
Map<String, dynamic> _clienteEcoServidor() => {
      'pagado_hasta': '2027-01-15',
      'cuenta_casa': 0,
      'estado': 'activo',
      'telefono': '53777777',
      'nombre': 'Eco Propio',
      'id': 77,
    };

void main() {
  group('primitivas · el tercer estado', () {
    setUp(_limpiar);

    test('eco de inscripción propia: equivalente en lote '
        'y en suelta, idéntico entre sí', () async {
      final db = await LocalDb.instance.db;
      final local = jsonEncode(_clienteLocalEco());
      await db.insert('clientes',
          {'id': 77, 'data': local, 'sync_seq': 0});
      final eco = jsonEncode(_clienteEcoServidor());
      expect(local, isNot(eco),
          reason: 'el vector exige que las cadenas difieran: '
              'si fueran iguales probaría el camino exacto');

      final lote = await LocalDb.instance
          .verificarCambiosMirror('clientes', [
        {'id': 77, 'dataJson': eco},
      ]);
      expect(lote[77]!['cambio'], isFalse);
      expect(lote[77]!['equivalente'], isTrue);

      final uno = await LocalDb.instance
          .verificarCambioMirror('clientes', 77, eco);
      expect(uno['cambio'], isFalse);
      expect(uno['equivalente'], isTrue);
      expect(uno['oldFoto'], lote[77]!['oldFoto']);
    });

    test('sin cambio exacto: cambio=false y equivalente=false '
        '(el tercer estado no se confunde con el exacto)',
        () async {
      final db = await LocalDb.instance.db;
      final mismo = jsonEncode({'nombre': 'A', 'id': 5});
      await db.insert('clientes',
          {'id': 5, 'data': mismo, 'sync_seq': 3});
      final r = await LocalDb.instance
          .verificarCambioMirror('clientes', 5, mismo);
      expect(r['cambio'], isFalse);
      expect(r['equivalente'], isFalse);
    });

    test('pagado_hasta recalculado por el servidor: '
        'CAMBIO, nunca equivalente', () async {
      final db = await LocalDb.instance.db;
      await db.insert('clientes', {
        'id': 77,
        'data': jsonEncode(_clienteLocalEco()),
        'sync_seq': 0,
      });
      final servidor = _clienteEcoServidor();
      servidor['pagado_hasta'] = '2027-01-29';
      final eco = jsonEncode(servidor);
      final r = await LocalDb.instance
          .verificarCambioMirror('clientes', 77, eco);
      expect(r['cambio'], isTrue,
          reason: 'ninguna clave de negocio está en la '
              'lista de exclusión: el recálculo manda');
      expect(r['equivalente'], isFalse);
    });

    test('anulado vivo: la marca de negocio NO se descarta',
        () async {
      final db = await LocalDb.instance.db;
      // Local: el reflejo optimista de reflejarEditarPago
      // (monto double) + la marca de anulación de F-18.
      await db.insert('pagos', {
        'id': 31,
        'data': jsonEncode({
          'id': 31,
          'cliente_id': 77,
          'monto': 2000.0,
          'metodo': 'efectivo',
          'anulado': 1,
        }),
        'sync_seq': 10,
      });
      // Servidor: la misma fila SIN anulado (la op de
      // anulación murió por otra vía; el pago sigue vivo).
      final eco = jsonEncode({
        'metodo': 'efectivo',
        'monto': 2000,
        'cliente_id': 77,
        'id': 31,
      });
      final r = await LocalDb.instance
          .verificarCambioMirror('pagos', 31, eco);
      expect(r['cambio'], isTrue,
          reason: 'si anulado se descartara, la escritura '
              'se saltaría y la anulación optimista quedaría '
              'pegada sobre un pago vivo para siempre');
      expect(r['equivalente'], isFalse);
    });

    test('tipos normalizados: 2000.0 == 2000 y true == 1 '
        'salen equivalentes', () async {
      final db = await LocalDb.instance.db;
      await db.insert('pagos', {
        'id': 32,
        'data': jsonEncode({
          'id': 32,
          'cliente_id': 77,
          'monto': 2000.0,
          'metodo': 'efectivo',
        }),
        'sync_seq': 10,
      });
      final ecoPagos = jsonEncode({
        'metodo': 'efectivo',
        'monto': 2000,
        'cliente_id': 77,
        'id': 32,
      });
      final rp = await LocalDb.instance
          .verificarCambioMirror('pagos', 32, ecoPagos);
      expect(rp['equivalente'], isTrue);
      expect(rp['cambio'], isFalse);

      await db.insert('clientes', {
        'id': 78,
        'data': jsonEncode({'id': 78, 'nombre': 'B', 'protegido': true}),
        'sync_seq': 4,
      });
      final ecoClientes = jsonEncode(
          {'protegido': 1, 'nombre': 'B', 'id': 78});
      final rc = await LocalDb.instance
          .verificarCambioMirror('clientes', 78, ecoClientes);
      expect(rc['equivalente'], isTrue);
      expect(rc['cambio'], isFalse);
    });

    test('suplementos: foto_local se descarta, el resto '
        'manda (nombre distinto ⇒ cambio)', () async {
      final db = await LocalDb.instance.db;
      await db.insert('suplementos', {
        'id': 9,
        'data': jsonEncode({
          'id': 9,
          'nombre': 'Proteína',
          'foto_local': 'suplementos/9/foto.webp',
        }),
        'sync_seq': 2,
        'moneda': 'CUP',
      });
      final mismo = jsonEncode({'nombre': 'Proteína', 'id': 9});
      final r1 = await LocalDb.instance
          .verificarCambioMirror('suplementos', 9, mismo);
      expect(r1['equivalente'], isTrue);
      final distinto = jsonEncode({'nombre': 'Creatina', 'id': 9});
      final r2 = await LocalDb.instance
          .verificarCambioMirror('suplementos', 9, distinto);
      expect(r2['cambio'], isTrue);
      expect(r2['equivalente'], isFalse);
    });
  });

  group('primitivas · upsert ante el eco', () {
    setUp(_limpiar);

    test('upsertMirror: no reescribe la fila, conserva las '
        'marcas para sus lectores y repone el seq', () async {
      final db = await LocalDb.instance.db;
      final local = jsonEncode(_clienteLocalEco());
      await db.insert('clientes',
          {'id': 77, 'data': local, 'sync_seq': 0});
      final cambio = await LocalDb.instance.upsertMirror(
          'clientes', 77, _clienteEcoServidor(), 900);
      expect(cambio, isFalse);
      final fila = (await db.query('clientes',
              where: 'id=?', whereArgs: [77], limit: 1))
          .single;
      expect(fila['data'], local,
          reason: 'la fila local queda intacta: '
              'ultimo_pago_op_uuid y foto_local siguen ahí '
              'para sus lectores');
      expect(fila['sync_seq'], 900,
          reason: 'el seq SÍ se repone: la fila deja de ser '
              'invisible para manifiesto y purgas');
      final seqs =
          await LocalDb.instance.seqsFilasMirror('clientes', ['77']);
      expect(seqs['77'], 900);
      expect(
          await LocalDb.instance.contarMirrorConfirmadas('clientes'),
          1);
    });

    test('upsertMirror con cambio real: reescribe como hoy',
        () async {
      final db = await LocalDb.instance.db;
      await db.insert('clientes', {
        'id': 77,
        'data': jsonEncode(_clienteLocalEco()),
        'sync_seq': 0,
      });
      final servidor = _clienteEcoServidor();
      servidor['pagado_hasta'] = '2027-02-14';
      final cambio = await LocalDb.instance
          .upsertMirror('clientes', 77, servidor, 901);
      expect(cambio, isTrue);
      final fila = (await db.query('clientes',
              where: 'id=?', whereArgs: [77], limit: 1))
          .single;
      expect(fila['data'], jsonEncode(servidor));
      expect(fila['sync_seq'], 901);
    });

    test('upsertMirrorTexto: el eco tampoco reescribe y '
        'repone el seq', () async {
      final db = await LocalDb.instance.db;
      final local = jsonEncode(
          {'id': 'cierre-1', 'total': 1500, 'cerrado_por': 'jc'});
      await db.insert('turnos_cierre',
          {'id': 'cierre-1', 'data': local, 'sync_seq': 3});
      final cambio = await LocalDb.instance.upsertMirrorTexto(
          'turnos_cierre',
          'cierre-1',
          {'cerrado_por': 'jc', 'total': 1500, 'id': 'cierre-1'},
          44);
      expect(cambio, isFalse);
      final fila = (await db.query('turnos_cierre',
              where: 'id=?', whereArgs: ['cierre-1'], limit: 1))
          .single;
      expect(fila['data'], local);
      expect(fila['sync_seq'], 44);
    });
  });

  group('motor · el eco por el pull real', () {
    final servidor = _ServidorEco();

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      await servidor.arrancar();
      HttpOverrides.global = _RedirigirSupabase(servidor.puerto);
      await Supabase.initialize(
        url: 'https://mjttljkfzntwnzgwjnkk.supabase.co',
        publishableKey: 'test-anon-key',
      );
      await Supabase.instance.client.auth.signInWithPassword(
        email: 'jctr0602@ironbody.gym',
        password: 'x',
      );
    });

    tearDownAll(() async {
      await servidor.cerrar();
      HttpOverrides.global = null;
    });

    test('la fila optimista (seq 0) recibe su seq en el '
        'commit de la página y su data NO se reescribe',
        () async {
      await _limpiar();
      final db = LocalDb.instance;
      final d = await db.db;
      final local = jsonEncode(_clienteLocalEco());
      await d.insert('clientes',
          {'id': 77, 'data': local, 'sync_seq': 0});
      await db.setMeta('ultimo_manifiesto', hoyHabanaIso());
      expect(
          await db.contarMirrorConfirmadas('clientes'), 0,
          reason: 'antes del pull la fila es invisible '
              '(seq 0): el punto de partida del vector');

      final r = await SyncEngine.instance.run();
      expect(r.corrio, isTrue, reason: 'motivo=${r.motivoNoCorrio}');
      expect(r.error, isNull,
          reason: 'registro del servidor: ${servidor.registro}');

      final fila = (await d.query('clientes',
              where: 'id=?', whereArgs: [77], limit: 1))
          .single;
      expect(fila['data'], local,
          reason: 'el eco NO reescribió la fila: con la '
              'comparación cruda habría aterrizado el JSON '
              'del servidor y las marcas locales se habrían '
              'perdido en el espejo');
      expect(fila['sync_seq'], _seqEco,
          reason: 'el seq de la fila se repuso dentro del '
              'commit de la página');
      final seqs = await db.seqsFilasMirror('clientes', ['77']);
      expect(seqs['77'], _seqEco,
          reason: 'manifiesto limpio tras el eco: el seq '
              'por fila coincide con el del servidor');
      expect(await db.contarMirrorConfirmadas('clientes'), 1);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}

const _seqEco = 900;
const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

/// Doble mínimo de Supabase para el vector del eco: auth,
/// sync_estado y la fila 77 de sync_clientes; el resto,
/// vacío (pauta de actualizacion_135_convergencia_test).
class _ServidorEco {
  HttpServer? _srv;
  final List<String> registro = [];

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
          'app_metadata': {'provider': 'email'},
          'user_metadata': {},
          'created_at': '2026-01-01T00:00:00Z',
        },
      };

  Future<void> _atender(HttpRequest req) async {
    final path = req.uri.path;
    final q = req.uri.queryParameters;
    await utf8.decoder.bind(req).join();
    registro.add('${req.method} $path?${req.uri.query}');
    try {
      if (req.method == 'HEAD') {
        req.response.statusCode = 200;
        return req.response.close();
      }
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
        if (select.contains('actividad_seq')) {
          return _responder(req, 200, [
            {'actividad_seq': 0}
          ]);
        }
        if (select.contains('conteos')) {
          return _responder(req, 200, [
            {'conteos': <String, dynamic>{}}
          ]);
        }
        if (select.contains('tablas_seq')) {
          return _responder(req, 200, [
            {
              'tablas_seq': {'sync_clientes': _seqEco}
            }
          ]);
        }
        return _responder(req, 200, [
          {
            'id': 1,
            'server_seq': _seqEco,
            'ajustes': <String, dynamic>{},
            'usuarios': <dynamic>[],
            'actividad': <dynamic>[],
          }
        ]);
      }
      if (req.method == 'GET' && path == '/rest/v1/sync_clientes') {
        final gt = q['sync_seq'];
        final n = (gt != null && gt.startsWith('gt.'))
            ? int.tryParse(gt.substring(3)) ?? 0
            : 0;
        if (n >= _seqEco) return _responder(req, 200, '[]');
        return _responder(req, 200, [
          {
            'id': 77,
            'sync_seq': _seqEco,
            // PostgREST devuelve el jsonb como OBJETO.
            'data': _clienteEcoServidor(),
          }
        ]);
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

/// Reescribe SOLO el host de Supabase al servidor falso
/// local (copia de actualizacion_135_convergencia_test).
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
  Future<HttpClientRequest> deleteUrl(Uri url) =>
      _interno.deleteUrl(_u(url));
  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      _interno.head(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> headUrl(Uri url) => _interno.headUrl(_u(url));
  @override
  Future<HttpClientRequest> patch(
          String host, int port, String path) =>
      _interno.patch(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _interno.patchUrl(_u(url));
}
