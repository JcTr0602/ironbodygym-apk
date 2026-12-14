// ARGÓN M2-12 (CONFIRMADO PLENO) — al borrar una foto de
// progreso con la sesión vencida, el aviso era el
// equivocado o ninguno:
//  a) _eliminarReal lanzaba _ErrorSesionFotos en el 401
//     pero su propio catch genérico la tragaba y devolvía
//     false: salía «El servidor no eliminó la foto».
//  b) El aviso de fallo de borrado dependía de
//     _avisoSesionDado (la bandera de las miniaturas): si
//     una miniatura ya había avisado de la sesión, un
//     borrado fallido se quedaba SIN aviso.
//
// Cazador: la vía REAL (sin inyectar eliminarFoto ni
// descargarFoto) contra un HttpClient falso instalado
// con HttpOverrides.global — runWithClient no sirve
// aquí: los callbacks que disparan el http nacen en
// frames del Navigator, fuera de la zona del test.
//  a) admin_eliminar → 401 ⇒ snack de sesión vencida, no
//     el genérico.
//  b) miniatura 401 primero (bandera dada) y luego
//     admin_eliminar → 500 ⇒ el aviso «El servidor no
//     eliminó la foto» SÍ sale.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/fotos_progreso_nube_ficha.dart';

import 'jornada_ayudas.dart';

// PNG válido de 1×1 (el mismo truco de fotos_nube_ficha_test).
final _png1px = Uint8List.fromList(base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
    '+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));

typedef _Respondedor = ({int estado, List<int> bytes, String? tipo})
    Function(String accion);

class _CabecerasFalsas implements HttpHeaders {
  _CabecerasFalsas(this._tipoContenido);
  final String? _tipoContenido;
  final Map<String, List<String>> mapa = {};

  @override
  void set(String name, Object value,
      {bool preserveHeaderCase = false}) {
    mapa[name.toLowerCase()] = ['$value'];
  }

  @override
  void add(String name, Object value,
      {bool preserveHeaderCase = false}) {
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

class _RespuestaFalsa extends Stream<List<int>>
    implements HttpClientResponse {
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

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await stream.drain<void>();
  }

  @override
  Future<HttpClientResponse> close() =>
      _respuesta ??= _alCerrar(this);

  @override
  Future<HttpClientResponse> get done => close();

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('HttpClientRequest.${i.memberName}');
}

class _ClienteHttpFalso implements HttpClient {
  _ClienteHttpFalso(this._respondedor);
  final _Respondedor _respondedor;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    return _PeticionFalsa((req) async {
      final accion = req.headers['x-accion']?.first ?? '';
      final r = _respondedor(accion);
      return _RespuestaFalsa(r.estado, r.bytes, tipo: r.tipo);
    });
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('HttpClient.${i.memberName}');
}

class _OverridesHttp extends HttpOverrides {
  _OverridesHttp(this._cliente);
  final HttpClient _cliente;

  @override
  HttpClient createHttpClient(SecurityContext? context) => _cliente;
}

Future<void> _tocarFecha(WidgetTester tester, String fecha) async {
  await tester.tap(find.text(fecha));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _borrarDesdeElVisor(WidgetTester tester) async {
  await _tocarFecha(tester, '03/10/2026');
  await tester.pumpAndSettle();
  expect(find.text('Eliminar de la nube'), findsOneWidget);
  await tester.tap(find.text('Eliminar de la nube'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
  await tester.pumpAndSettle();
}

void main() {
  // Sin Supabase/AuthService inicializados, _cabeceras
  // lanzaría antes de la llamada http y la vía real no
  // se ejercitaría: el arnés deja la sesión en null de
  // forma segura.
  setUpAll(() async {
    await jornadaSetUpAll();
  });

  // OPT-SYNC G4 (adjudicación H1): la sección consulta
  // la caché en disco antes de la red; sin mock del
  // canal path_provider la llamada no vuelve bajo el
  // reloj de test y la celda queda en spinner. Y el
  // directorio es FRESCO por test: la caché persiste
  // entre montajes por diseño, y un test no puede
  // heredar los bytes que otro dejó en disco (la
  // miniatura de 12b saldría de disco y su 401 —el
  // escenario del test— nunca ocurriría). Solo arnés:
  // las aserciones no cambian.
  late Directory docsM2;
  setUp(() async {
    docsM2 = await Directory.systemTemp.createTemp('m2_12_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docsM2.path);
  });

  void instalarHttp(_Respondedor respondedor) {
    HttpOverrides.global =
        _OverridesHttp(_ClienteHttpFalso(respondedor));
    addTearDown(() => HttpOverrides.global = null);
  }

  Future<void> montar(WidgetTester tester,
      {int clienteId = 5, String fotoId = 'f1'}) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SeccionFotosProgresoNube(
            clienteId: clienteId,
            cargarFotos: () async => [
              {'id': fotoId, 'fecha': '2026-10-03'},
            ],
            // descargarFoto y eliminarFoto SIN inyectar:
            // la vía real contra el HttpClient falso.
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'M2-12a · eliminar con sesión vencida (401 real): '
      'se dice sesión, no «no eliminó»', (tester) async {
    instalarHttp((accion) {
      if (accion == 'admin_descargar') {
        return (estado: 200, bytes: _png1px, tipo: 'image/png');
      }
      if (accion == 'admin_eliminar') {
        return (estado: 401, bytes: const <int>[], tipo: null);
      }
      return (estado: 404, bytes: const <int>[], tipo: null);
    });
    await montar(tester);
    await _borrarDesdeElVisor(tester);

    expect(
        find.text(
            'La sesión venció. Vuelve a entrar e inténtalo de nuevo.'),
        findsOneWidget,
        reason: 'el 401 al eliminar es sesión vencida y se '
            'dice como tal');
    expect(
        find.text('El servidor no eliminó la foto. Inténtalo de nuevo.'),
        findsNothing);
  });

  testWidgets(
      'M2-12b · la bandera de miniaturas no se come el '
      'aviso de un borrado fallido', (tester) async {
    var descargas = 0;
    instalarHttp((accion) {
      if (accion == 'admin_descargar') {
        descargas++;
        // La primera descarga (miniatura) cae con 401:
        // la sección avisa de la sesión y la bandera
        // _avisoSesionDado queda dada. El reintento al
        // tocar la celda ya descarga bien.
        if (descargas == 1) {
          return (estado: 401, bytes: const <int>[], tipo: null);
        }
        return (estado: 200, bytes: _png1px, tipo: 'image/png');
      }
      if (accion == 'admin_eliminar') {
        return (estado: 500, bytes: const <int>[], tipo: null);
      }
      return (estado: 404, bytes: const <int>[], tipo: null);
    });
    // Cliente/foto DISTINTOS de los de M2-12a: la caché
    // de disco de fotos (1.50) sobrevive entre tests del
    // mismo proceso y, con la misma clave, la miniatura
    // saldría de caché sin tocar la red — el 401 nunca
    // ocurriría y el aviso de sesión no nacería.
    await montar(tester, clienteId: 6, fotoId: 'f2');

    // La miniatura falló por sesión: su aviso salió (con
    // SU texto, el de las fotos).
    expect(
        find.text('La sesión venció. Vuelve a entrar para ver las fotos.'),
        findsOneWidget);
    // Dejar que el snack se vaya antes del borrado.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await _borrarDesdeElVisor(tester);

    expect(
        find.text('El servidor no eliminó la foto. Inténtalo de nuevo.'),
        findsOneWidget,
        reason: 'el borrado falló (500) y su aviso no '
            'depende de la bandera de las miniaturas');
  });
}
