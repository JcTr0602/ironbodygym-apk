// CAZA-FICHA400 — la precarga del listado de fotos de
// progreso en la nube NO puede dejar escapar su error.
//
// Cadena cazada (FASE_INSTABOX_PARALELO, Fase 2): al abrir
// la ficha del dueño, PrecargaFotosProgreso.precargar
// dispara cargarFotosProgresoNubeReal en segundo plano.
// Su limpieza colgaba de `f.whenComplete(...)` sobre el
// futuro CRUDO: ese futuro derivado no tenía a nadie
// escuchando, y si la lista fallaba con un error que no
// es de sesión (la EF responde 500 si su consulta falla;
// la pasarela puede dar 502/503; el timeout de 12 s es
// otra vía), el error escapaba como error asíncrono NO
// manejado aunque existiera un `then(onError:)` — ese
// solo cubre a SU futuro derivado, no al de whenComplete.
// En producción no tumba la ficha (la sección atrapa su
// propia espera y pinta su aviso con Reintentar, y el
// manejador global devuelve true), pero AppLog vuelca
// todo error asíncrono no clasificado a last_crash.json
// y al siguiente arranque se ingiere como FATAL: un
// crash fantasma por cada precarga fallida (el patrón
// de falsos FATAL que YS-8 ya curó para el refresco de
// token). En tests, el error sin atrapar tumba el test
// que abre la ficha (16 rojos en InstaBox con el cliente
// falso del binding, que responde 400 a todo).
//
// Cazadores:
//  F400-1 la precarga contra un HTTP que responde 400
//         no deja NINGÚN error sin atrapar en su zona y
//         el vuelo se limpia igual que con éxito.
//  F400-2 la sección, sin cargador inyectado y con la
//         nube respondiendo 400, abre con su aviso
//         honesto y su Reintentar (la ficha no cae).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/fotos_progreso_nube_ficha.dart';

import 'jornada_ayudas.dart';

// ── HttpClient falso que responde un estado fijo a todo
// (la misma pauta de argon_m2_12_fotos_sesion_test). ──

class _CabecerasFalsas implements HttpHeaders {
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
  ContentType? get contentType => null;

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('HttpHeaders.${i.memberName}');
}

class _RespuestaFalsa extends Stream<List<int>>
    implements HttpClientResponse {
  _RespuestaFalsa(this.statusCode);

  @override
  final int statusCode;

  @override
  final HttpHeaders headers = _CabecerasFalsas();

  @override
  int get contentLength => 0;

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
    return const Stream<List<int>>.empty().listen(onData,
        onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  }

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('HttpClientResponse.${i.memberName}');
}

class _PeticionFalsa implements HttpClientRequest {
  _PeticionFalsa(this._estado);
  final int _estado;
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
  final HttpHeaders headers = _CabecerasFalsas();

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await stream.drain<void>();
  }

  @override
  Future<HttpClientResponse> close() async =>
      _respuesta ??= Future.value(_RespuestaFalsa(_estado));

  @override
  Future<HttpClientResponse> get done => close();

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('HttpClientRequest.${i.memberName}');
}

class _ClienteHttpFalso implements HttpClient {
  _ClienteHttpFalso(this._estado);
  final int _estado;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _PeticionFalsa(_estado);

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

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
  });

  void instalarHttp400() {
    HttpOverrides.global = _OverridesHttp(_ClienteHttpFalso(400));
    addTearDown(() => HttpOverrides.global = null);
  }

  testWidgets(
      'F400-1 · la precarga con HTTP 400 no deja escapar '
      'el error y el vuelo se limpia', (tester) async {
    instalarHttp400();
    // Sesión de dueño: sin token, la llamada ni sale
    // (sesión vencida) y no es la cadena cazada.
    await jornadaSesionDueno(tester);

    final errores = <Object>[];
    await tester.runAsync(() async {
      await runZonedGuarded<Future<void>>(() async {
        PrecargaFotosProgreso.precargar(909001);
        // Margen real para que la llamada falsa complete
        // y toda la cadena de futuros se asiente.
        await Future<void>.delayed(
            const Duration(milliseconds: 500));
      }, (e, s) {
        errores.add(e);
      });
    });

    expect(errores, isEmpty,
        reason: 'el error de una precarga que nadie '
            'consuma no debe escapar como error asíncrono '
            'no manejado (en producción AppLog lo vuelca '
            'como crash fantasma): $errores');
    expect(PrecargaFotosProgreso.tomar(909001), isNull,
        reason: 'el vuelo se limpia aunque la lista '
            'falle: la próxima ficha vuelve a intentarlo');
  });

  testWidgets(
      'F400-2 · la sección abre con su aviso y Reintentar '
      'aunque la nube responda 400', (tester) async {
    instalarHttp400();
    await jornadaSesionDueno(tester);

    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SeccionFotosProgresoNube(clienteId: 909002),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(
        find.text('No se pudieron verificar sus fotos en la nube.'),
        findsOneWidget,
        reason: 'el fallo de la lista se degrada a su '
            'aviso honesto: la ficha abre igual');
    expect(find.text('Reintentar'), findsOneWidget);
  });
}
