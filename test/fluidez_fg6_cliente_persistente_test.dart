/// Fluidez F-G6 (adjudicación Hydrogen de superficies §2.2) —
/// el cliente HTTP persistente de FotoCache.
///
/// Antes, cada descarga de foto (y cada reintento tras 401)
/// creaba un cliente nuevo y pagaba el apretón de manos
/// TCP+TLS completo. Lo que entra en este lanzamiento:
///  1. un único cliente perezoso (IOClient con idleTimeout
///     y connectionTimeout de 15 s) reutilizado por todas las
///     descargas;
///  2. cierre y anulación dentro de limpiarTodo — la
///     siguiente descarga crea otro;
///  3. descarte del cliente ante SocketException (socket
///     half-open), sin reintentos en bucle;
///  4. el reintento tras 401 sigue vivo CON el cliente
///     persistente: las cabeceras viajan por petición y el
///     segundo intento sale con el token nuevo por el MISMO
///     cliente.
/// La sonda _hayRed de la cola NO se toca en esta pieza
/// (diferida a la 1.40 por la adjudicación).
///
/// Arnés: HttpClient falso contador instalado con
/// HttpOverrides.global (pauta de argon_m2_12) + canal
/// path_provider a un directorio fresco por test. La sesión
/// del test del 401 se siembra con setInitialSession (pauta
/// de jornada_ayudas) y la «rotación del fondo» se simula
/// reescribiendo la sesión persistida, como en
/// sesion_dueno_refresco_test.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/fotos.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _png1px = Uint8List.fromList(base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
    '+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));

String _b64(Object o) =>
    base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');

String _jwt(int expEpoch, String marca) {
  final h = _b64({'alg': 'HS256', 'typ': 'JWT'});
  final p = _b64({
    'sub': '00000000-0000-0000-0000-0000000000f6',
    'aud': 'authenticated',
    'exp': expEpoch,
    'iat': expEpoch - 3600,
    'email': 'fg6@ironbody.local',
    'role': 'authenticated',
    'jti': marca,
  });
  return '$h.$p.firma-de-mentira';
}

final _clavePersistida =
    'sb-${Uri.parse(AppConfig.supabaseUrl).host.split('.').first}-auth-token';

class _CabecerasFalsas implements HttpHeaders {
  _CabecerasFalsas(this._tipoContenido);
  final String? _tipoContenido;
  final Map<String, List<String>> mapa = {};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    mapa[name.toLowerCase()] = ['$value'];
  }

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    (mapa[name.toLowerCase()] ??= []).add('$value');
  }

  @override
  void forEach(void Function(String name, List<String> values) action) {
    mapa.forEach(action);
  }

  @override
  List<String>? operator [](String name) => mapa[name.toLowerCase()];

  @override
  String? value(String name) => mapa[name.toLowerCase()]?.join(',');

  @override
  ContentType? get contentType =>
      _tipoContenido == null ? null : ContentType.parse(_tipoContenido!);

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('HttpHeaders.${i.memberName}');
}

class _RespuestaFalsa extends Stream<List<int>> implements HttpClientResponse {
  _RespuestaFalsa(this.statusCode, this._bytes, {String? tipo})
      : headers = _cabecerasDe(tipo);

  static _CabecerasFalsas _cabecerasDe(String? tipo) {
    final c = _CabecerasFalsas(tipo);
    if (tipo != null) c.mapa['content-type'] = [tipo];
    return c;
  }

  @override
  final int statusCode;
  final List<int> _bytes;

  @override
  final HttpHeaders headers;

  @override
  int get contentLength => _bytes.length;

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  String get reasonPhrase => '';

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  X509Certificate? get certificate => null;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(void Function(List<int>)? onData,
      {Function? onError, void Function()? onDone, bool? cancelOnError}) {
    return Stream<List<int>>.value(_bytes).listen(onData,
        onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  }

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('HttpClientResponse.${i.memberName}');
}

/// Lo que el respondedor decide por petición: un estado y
/// bytes, o un error de transporte que openUrl lanza.
typedef _Decision = Future<_RespuestaFalsa> Function(
    String metodo, Uri url, Map<String, List<String>> cabeceras);

class _PeticionFalsa implements HttpClientRequest {
  _PeticionFalsa(this._alCerrar);
  final Future<HttpClientResponse> Function(_PeticionFalsa) _alCerrar;
  Future<HttpClientResponse>? _respuesta;

  @override
  bool followRedirects = true;

  @override
  int maxRedirects = 5;

  @override
  int contentLength = -1;

  @override
  bool persistentConnection = true;

  @override
  Encoding encoding = utf8;

  @override
  final HttpHeaders headers = _CabecerasFalsas(null);

  Map<String, List<String>> get cabeceras =>
      (headers as _CabecerasFalsas).mapa;

  @override
  void add(List<int> datos) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await stream.drain<void>();
  }

  @override
  Future<HttpClientResponse> close() => _respuesta ??= _alCerrar(this);

  @override
  Future<HttpClientResponse> get done => close();

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('HttpClientRequest.${i.memberName}');
}

class _ClienteHttpFalso implements HttpClient {
  _ClienteHttpFalso(this._decision);
  final _Decision _decision;

  bool cerrado = false;
  final List<Uri> peticiones = [];

  @override
  Duration idleTimeout = const Duration(seconds: 3);

  @override
  Duration? connectionTimeout = const Duration(seconds: 3);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    peticiones.add(url);
    return _PeticionFalsa((req) => _decision(method, url, req.cabeceras));
  }

  @override
  void close({bool force = false}) {
    cerrado = true;
  }

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('HttpClient.${i.memberName}');
}

class _OverridesContadora extends HttpOverrides {
  _OverridesContadora(this._decision);
  final _Decision _decision;
  final List<_ClienteHttpFalso> creados = [];

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final c = _ClienteHttpFalso(_decision);
    creados.add(c);
    return c;
  }
}

void main() {
  late Directory docs;
  late _OverridesContadora overrides;

  /// Respondedor intercambiable por test.
  _Decision decision = (m, url, cab) async =>
      _RespuestaFalsa(200, _png1px, tipo: 'image/png');

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: 'dummy-key',
    );
    Supabase.instance.client.auth.stopAutoRefresh();
  });

  setUp(() async {
    docs = await Directory.systemTemp.createTemp('fg6_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    decision = (m, url, cab) async =>
        _RespuestaFalsa(200, _png1px, tipo: 'image/png');
    overrides = _OverridesContadora((m, url, cab) => decision(m, url, cab));
    HttpOverrides.global = overrides;
    await FotoCache.instance.limpiarTodo();
  });

  tearDown(() async {
    HttpOverrides.global = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'), null);
    try {
      await Supabase.instance.client.auth.signOut();
    } catch (_) {}
  });

  testWidgets('1 · dos descargas reutilizan UN solo cliente',
      (tester) async {
    late File? a, b;
    await tester.runAsync(() async {
      a = await FotoCache.instance.obtener('clientes/1/aaa_display.webp');
      b = await FotoCache.instance.obtener('clientes/2/bbb_display.webp');
    });
    expect(a, isNotNull);
    expect(b, isNotNull);
    expect(overrides.creados.length, 1,
        reason: 'la segunda descarga reutiliza el cliente '
            'persistente: no paga otro apretón de manos');
    expect(overrides.creados.single.peticiones.length, 2,
        reason: 'ambas peticiones salieron por el mismo cliente');
    expect(overrides.creados.single.idleTimeout,
        const Duration(seconds: 15),
        reason: 'el cliente nace con el idleTimeout adjudicado');
    expect(overrides.creados.single.connectionTimeout,
        const Duration(seconds: 15));
  });

  testWidgets('2 · el reintento tras 401 sale por el mismo '
      'cliente y con el token nuevo', (tester) async {
    final jwtViejo = _jwt(4102444800, 'viejo');
    final jwtNuevo = _jwt(4102444800, 'nuevo');
    final autorizaciones = <String?>[];

    await tester.runAsync(() async {
      final sesion = jsonEncode({
        'access_token': jwtViejo,
        'token_type': 'bearer',
        'expires_in': 3600,
        'expires_at': 4102444800,
        'refresh_token': 'rt-viejo',
        'user': {
          'id': '00000000-0000-0000-0000-0000000000f6',
          'aud': 'authenticated',
          'email': 'fg6@ironbody.local',
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
          'created_at': '2024-01-01T00:00:00.000Z',
        },
      });
      await Supabase.instance.client.auth.setInitialSession(sesion);
      // La persistida debe quedar sincronizada con la de
      // memoria antes de simular la rotación (misma pauta
      // que sesion_dueno_refresco_test).
      final prefs = await SharedPreferences.getInstance();
      for (var i = 0; i < 40; i++) {
        await prefs.reload();
        final s = prefs.getString(_clavePersistida);
        if (s != null && s.contains('rt-viejo')) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      decision = (m, url, cab) async {
        if (!url.path.contains('/storage/v1/object/')) {
          return _RespuestaFalsa(200, utf8.encode('{}'),
              tipo: 'application/json');
        }
        final auth = cab['authorization']?.first;
        autorizaciones.add(auth);
        if (auth == 'Bearer $jwtViejo') {
          // El «fondo» rotó la sesión persistida mientras
          // esta descarga viajaba: el pipeline debe adoptar
          // el token nuevo, no re-presentar el rechazado.
          final cruda = prefs.getString(_clavePersistida);
          if (cruda != null) {
            final mapa = jsonDecode(cruda) as Map<String, dynamic>;
            mapa['access_token'] = jwtNuevo;
            mapa['refresh_token'] = 'rt-nuevo';
            mapa['expires_at'] = 4102444800;
            await prefs.setString(_clavePersistida, jsonEncode(mapa));
          }
          return _RespuestaFalsa(401, const <int>[],
              tipo: 'application/json');
        }
        if (auth == 'Bearer $jwtNuevo') {
          return _RespuestaFalsa(200, _png1px, tipo: 'image/webp');
        }
        return _RespuestaFalsa(403, const <int>[],
            tipo: 'application/json');
      };

      final f =
          await FotoCache.instance.obtener('clientes/9/ccc_display.webp');
      expect(f, isNotNull,
          reason: 'el reintento con el token nuevo aterriza la foto');
      expect(AuthService().session?.accessToken, jwtNuevo,
          reason: 'el pipeline adoptó la sesión rotada');
    });
    expect(autorizaciones, ['Bearer $jwtViejo', 'Bearer $jwtNuevo'],
        reason: 'primer intento con el token de la sesión y '
            'reintento con el nuevo, en ese orden');
    expect(overrides.creados.length, 1,
        reason: 'el reintento reutiliza el cliente persistente');
  });

  testWidgets('3 · limpiarTodo cierra el cliente y la '
      'siguiente descarga crea otro', (tester) async {
    await tester.runAsync(() async {
      final a =
          await FotoCache.instance.obtener('clientes/3/ddd_display.webp');
      expect(a, isNotNull);
      expect(overrides.creados.length, 1);
      final primero = overrides.creados.single;
      expect(primero.cerrado, isFalse);
      await FotoCache.instance.limpiarTodo();
      expect(primero.cerrado, isTrue,
          reason: 'ningún socket del pool sobrevive al '
              'cierre de sesión');
      final b =
          await FotoCache.instance.obtener('clientes/4/eee_display.webp');
      expect(b, isNotNull);
    });
    expect(overrides.creados.length, 2,
        reason: 'tras limpiarTodo el cliente se recrea '
            'perezosamente en el primer uso');
    expect(overrides.creados[1].cerrado, isFalse);
  });

  testWidgets('4 · una descarga en vuelo durante limpiarTodo '
      'se descarta por generación, como hoy', (tester) async {
    // Los Completer nacen DENTRO de runAsync (zona real):
    // un Completer creado en la zona falsa de testWidgets
    // no despierta a quien espera en la zona real, aunque
    // la petición sí llegue (lo cazó la primera corrida).
    late File? f;
    await tester.runAsync(() async {
      final llegada = Completer<void>();
      final compuerta = Completer<void>();
      decision = (m, url, cab) async {
        if (!llegada.isCompleted) llegada.complete();
        await compuerta.future;
        return _RespuestaFalsa(200, _png1px, tipo: 'image/webp');
      };
      final futuro =
          FotoCache.instance.obtener('clientes/5/fff_display.webp');
      await llegada.future.timeout(const Duration(seconds: 10));
      await FotoCache.instance.limpiarTodo();
      compuerta.complete();
      f = await futuro;
      expect(f, isNull,
          reason: 'la generación subió durante el vuelo: el '
              'resultado es de la sesión saliente y se descarta');
      final enCache =
          await FotoCache.instance.enCache('clientes/5/fff_display.webp');
      expect(enCache, isNull,
          reason: 'nada de la descarga descartada aterriza '
              'en la caché');
    });
  });

  testWidgets('5 · un SocketException descarta el cliente: '
      'la siguiente descarga lo recrea', (tester) async {
    var fallar = true;
    decision = (m, url, cab) async {
      if (fallar) throw const SocketException('sin ruta al host');
      return _RespuestaFalsa(200, _png1px, tipo: 'image/webp');
    };
    await tester.runAsync(() async {
      final a =
          await FotoCache.instance.obtener('clientes/6/ggg_display.webp');
      expect(a, isNull,
          reason: 'el fallo de transporte es un fallo de '
              'descarga normal, sin reintentos en bucle');
      expect(overrides.creados.length, 1);
      fallar = false;
      final b =
          await FotoCache.instance.obtener('clientes/7/hhh_display.webp');
      expect(b, isNotNull);
    });
    expect(overrides.creados.length, 2,
        reason: 'el cliente con el socket roto se descartó '
            'y la siguiente descarga creó uno nuevo');
  });
}
