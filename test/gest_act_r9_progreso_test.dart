// test/gest_act_r9_progreso_test.dart (Gestion)
// CORRECCIÓN DEL ACTUALIZADOR 1.43 (especificación
// §7 del diagnóstico del parche de GymCuba, 2026-12-03;
// la corrección es de las TRES apps y en Gestión es
// compuerta de entrega de la 1.43):
// P2 · el motor persiste `descargando` ANTES del
//      primer byte y vuelca por fracción (64 KB en
//      tramos < 4 MB) y por tiempo — un parche de
//      648 KB deja de ser invisible.
// P3 · la pantalla dice la etapa en palabras mientras
//      trabaja («Pidiendo el enlace…», «Comprobando
//      el parche…», «Descargando…»).
// P4 · cota de estancamiento de la aplicación del
//      parche: un % congelado con el servicio «vivo»
//      sale por el error del aplicador a los 60 s.
// P5 · Cancelar operativo durante la descarga del
//      parche: corta la pasada y el estado vuelve a
//      `ofrecida` con el parcial a salvo.
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_controlador.dart';
import 'package:ironbody_gym/actualizador_descarga.dart';
import 'package:ironbody_gym/actualizador_estado.dart';
import 'package:ironbody_gym/actualizador_fuente.dart';
import 'package:ironbody_gym/actualizador_nativo.dart';
import 'package:ironbody_gym/actualizador_telemetria.dart';
import 'package:ironbody_gym/actualizador_verificacion.dart';
import 'package:ironbody_gym/ui/actualizar_app_screen.dart';
import 'package:ironbody_gym/version_aviso.dart';

String shaDe(List<int> bytes) => sha256.convert(bytes).toString();

// ── Dobles del puente (espejo de los de R8) ─────────

class PuenteDoble implements PuenteActualizador {
  int versionInstalada = 41;
  String certificado = 'cert-bueno';
  int? espacio = 1 << 40;
  String red = 'wifi';

  @override
  Future<InfoApk?> infoInstalada() async => InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: versionInstalada,
      certificadoSha256: certificado);

  @override
  Future<InfoApk?> infoApk(String ruta) async => InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: 43,
      certificadoSha256: certificado);

  @override
  Future<bool> puedeInstalarPaquetes() async => true;

  @override
  Future<bool> abrirAjustesInstalacion() async => true;

  @override
  Future<int?> espacioLibreBytes(String ruta) async => espacio;

  @override
  Future<bool> instalarApk(String ruta) async => true;

  @override
  Future<String> tipoRed() async => red;
}

class PuenteDeltaDoble implements PuenteDelta {
  PuenteDeltaDoble(this.rutaOrigen);

  final String rutaOrigen;
  bool splits = false;
  bool sinRuta = false;
  List<int> bytesReconstruidos = const [];
  String estadoReportado = 'terminada';
  bool arranca = true;
  int aplicaciones = 0;

  @override
  Future<RutaApkInstalada?> rutaApkInstalada() async {
    if (sinRuta) return null;
    return RutaApkInstalada(ruta: rutaOrigen, haySplits: splits);
  }

  @override
  Future<bool> aplicarParche({
    required String rutaOrigen,
    required String rutaParche,
    required String rutaDestino,
    required int tamanoDestinoBytes,
  }) async {
    aplicaciones++;
    if (!arranca) return false;
    if (estadoReportado == 'terminada') {
      await File(rutaDestino).writeAsBytes(bytesReconstruidos);
    }
    return true;
  }

  @override
  Future<ProgresoAplicacion> progresoAplicacion() async =>
      ProgresoAplicacion(
        estado: estadoReportado,
        porcentaje: estadoReportado == 'terminada' ? 1 : 0.5,
      );

  @override
  Future<void> cancelarAplicacion() async {}
}

class FuenteDoble implements FuenteActualizacion {
  FuenteDoble(this.oferta);
  OfertaActualizacion? oferta;
  EstadoReleaseRemoto remoto = EstadoReleaseRemoto.desconocido;

  @override
  Future<OfertaActualizacion?> ofertaVigente() async => oferta;

  @override
  Future<OfertaActualizacion?> renovarUrl(
          OfertaActualizacion pedida) async =>
      oferta;

  @override
  Future<EstadoReleaseRemoto> estadoRemoto(String releaseId) async =>
      remoto;
}

/// Fuente que responde la primera vez (el refresco al
/// abrir) y se cuelga en las siguientes (la pasada que
/// la pantalla espera): deja la pantalla en
/// `ofrecida` + trabajando, el hueco que P3 pinta.
class FuenteQueSeCuelga implements FuenteActualizacion {
  FuenteQueSeCuelga(this.oferta);
  final OfertaActualizacion? oferta;
  int llamadas = 0;

  @override
  Future<OfertaActualizacion?> ofertaVigente() {
    llamadas++;
    if (llamadas == 1) return Future.value(oferta);
    return Completer<OfertaActualizacion?>().future;
  }

  @override
  Future<OfertaActualizacion?> renovarUrl(
          OfertaActualizacion pedida) async =>
      oferta;

  @override
  Future<EstadoReleaseRemoto> estadoRemoto(String releaseId) async =>
      EstadoReleaseRemoto.desconocido;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late List<int> bytesApk;
  late List<int> bytesOrigen;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('act_r9_');
    bytesApk = List<int>.generate(4096, (i) => (i * 7) % 251);
    bytesOrigen = List<int>.generate(3900, (i) => (i * 3) % 241);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  OfertaActualizacion ofertaConParche(List<int> bytesParche) {
    return OfertaActualizacion(
      releaseId: 'rel-9',
      version: '1.43.0',
      versionCode: 43,
      tamanoBytes: bytesApk.length,
      sha256: shaDe(bytesApk),
      urlDescarga: 'https://example.test/app.apk',
      urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
      certificadoSha256: 'cert-bueno',
      parche: ParcheOferta(
        desdeVersionCode: 41,
        desdeTamanoBytes: bytesOrigen.length,
        desdeSha256: shaDe(bytesOrigen),
        tamanoBytes: bytesParche.length,
        sha256: shaDe(bytesParche),
        urlDescarga: 'https://example.test/parche.bsdiff',
        urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
        etag: 'etag-parche-9',
      ),
    );
  }

  group('P2 · progreso del motor en tramos pequeños', () {
    test('el parche vuelca por fracción: hay estados '
        'descargando intermedios y el primero es '
        'descargando ANTES del primer byte', () async {
      // Un «parche» de 200 KB servido en bloques de
      // 16 KB: con el umbral viejo de 1 MB jamás se
      // persistía un byte intermedio.
      final bytesParche =
          List<int>.generate(200 * 1024, (i) => (i * 13) % 241);
      final bloques = <List<int>>[
        for (var i = 0; i < bytesParche.length; i += 16 * 1024)
          bytesParche.sublist(
              i,
              i + 16 * 1024 > bytesParche.length
                  ? bytesParche.length
                  : i + 16 * 1024),
      ];
      final cliente = MockClient.streaming((req, body) async {
        return http.StreamedResponse(
          Stream.fromIterable(bloques),
          200,
          headers: {'etag': 'etag-parche-9'},
        );
      });
      final a = ActualizacionesRaiz.almacenEn(tmp, 'rel-9');
      await a.asegurar();
      final oferta = ofertaConParche(bytesParche);
      await a.guardarEstado(EstadoDescarga.deOferta(oferta));
      final estados = <EstadoDescarga>[];
      final d = DescargadorActualizacion(cliente: cliente);
      final r = await d.descargarParche(
        almacen: a,
        estado: (await a.leerEstado())!,
        oferta: oferta,
        renovarUrl: (o) async => o,
        bytesDestinoScratch: bytesApk.length,
        margenEspacioBytes: 1024,
        alProgreso: estados.add,
      );
      expect(r.completa, isTrue);
      // El primer estado persistido de la pasada ya es
      // `descargando` (antes de pedir un byte), con 0.
      expect(estados.first.fase, FaseDescarga.descargando);
      expect(estados.first.parcheDownloadedBytes, 0);
      // Y hay progreso intermedio persistido: al menos
      // un estado descargando con bytes entre 0 y el
      // total (el volcado por fracción de 64 KB).
      final intermedios = estados.where((e) =>
          e.fase == FaseDescarga.descargando &&
          e.parcheDownloadedBytes > 0 &&
          e.parcheDownloadedBytes < bytesParche.length);
      expect(intermedios, isNotEmpty,
          reason: 'sin volcado intermedio: el parche '
              'volvería a ser invisible');
      expect(
          intermedios.any((e) =>
              e.parcheDownloadedBytes == 64 * 1024),
          isTrue,
          reason: 'el primer volcado debe ser a los '
              '64 KB del tramo pequeño');
    });

    test('el volcado por TIEMPO persiste progreso '
        'aunque ningún bloque llegue a 64 KB', () async {
      // 40 KB en 5 bloques de 8 KB con pausas reales:
      // solo el volcado por tiempo (50 ms) puede dejar
      // estados intermedios.
      final bytesParche =
          List<int>.generate(40 * 1024, (i) => (i * 7) % 251);
      Stream<List<int>> flujo() async* {
        for (var i = 0; i < bytesParche.length; i += 8 * 1024) {
          await Future<void>.delayed(
              const Duration(milliseconds: 90));
          yield bytesParche.sublist(i, i + 8 * 1024);
        }
      }

      final cliente = MockClient.streaming((req, body) async {
        return http.StreamedResponse(
          flujo(),
          200,
          headers: {'etag': 'etag-parche-9'},
        );
      });
      final a = ActualizacionesRaiz.almacenEn(tmp, 'rel-9');
      await a.asegurar();
      final oferta = ofertaConParche(bytesParche);
      await a.guardarEstado(EstadoDescarga.deOferta(oferta));
      final estados = <EstadoDescarga>[];
      final d = DescargadorActualizacion(
        cliente: cliente,
        intervaloVolcado: const Duration(milliseconds: 50),
      );
      final r = await d.descargarParche(
        almacen: a,
        estado: (await a.leerEstado())!,
        oferta: oferta,
        renovarUrl: (o) async => o,
        bytesDestinoScratch: bytesApk.length,
        margenEspacioBytes: 1024,
        alProgreso: estados.add,
      );
      expect(r.completa, isTrue);
      final intermedios = estados.where((e) =>
          e.fase == FaseDescarga.descargando &&
          e.parcheDownloadedBytes > 0 &&
          e.parcheDownloadedBytes < bytesParche.length);
      expect(intermedios, isNotEmpty,
          reason: 'el volcado por tiempo no persistió '
              'ningún progreso intermedio');
    });
  });

  group('P5 · cancelar la descarga', () {
    test('cancelar a media pasada: resultado '
        'cancelada, estado ofrecida y parcial a salvo',
        () async {
      final contenido =
          List<int>.generate(100 * 1024, (i) => (i * 3) % 251);
      final oferta = OfertaActualizacion(
        releaseId: 'rel-9',
        version: '1.43.0',
        versionCode: 43,
        tamanoBytes: contenido.length,
        sha256: shaDe(contenido),
        etag: '"e9"',
        urlDescarga: 'https://example.test/app.apk',
        urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
      );
      final controladorFlujo = StreamController<List<int>>();
      final cliente = MockClient.streaming((req, body) async {
        return http.StreamedResponse(
          controladorFlujo.stream,
          200,
          headers: {'etag': '"e9"'},
        );
      });
      final a = ActualizacionesRaiz.almacenEn(tmp, 'rel-9');
      await a.asegurar();
      await a.guardarEstado(EstadoDescarga.deOferta(oferta));
      final d = DescargadorActualizacion(cliente: cliente);
      final futuro = d.descargar(
        almacen: a,
        estado: (await a.leerEstado())!,
        oferta: oferta,
        renovarUrl: (o) async => o,
      );
      // Primer bloque de 64 KB: el volcado por
      // fracción lo persiste en el acto.
      controladorFlujo.add(contenido.sublist(0, 64 * 1024));
      var persistidos = 0;
      for (var i = 0; i < 100 && persistidos == 0; i++) {
        await Future<void>.delayed(
            const Duration(milliseconds: 20));
        persistidos = (await a.leerEstado())?.downloadedBytes ?? 0;
      }
      expect(persistidos, 64 * 1024,
          reason: 'el primer bloque debió persistirse '
              'por el volcado por fracción de 64 KB');
      d.pedirCancelacion();
      // El siguiente bloque despierta el bucle, que
      // honra la cancelación ANTES de escribirlo.
      controladorFlujo.add(contenido.sublist(64 * 1024, 80 * 1024));
      await controladorFlujo.close();
      final r = await futuro.timeout(const Duration(seconds: 15));
      expect(r.cancelada, isTrue);
      expect(r.completa, isFalse);
      expect(r.pausa, isNull);
      expect(r.error, isNull);
      final est = await a.leerEstado();
      expect(est!.fase, FaseDescarga.ofrecida);
      expect(est.downloadedBytes, 64 * 1024);
      expect(await a.parcial.length(), 64 * 1024);
    });
  });

  group('P4 · cota de estancamiento de la aplicación', () {
    test('un % congelado con el servicio «aplicando» '
        'sale por el descarte (no cuelga para siempre)',
        () async {
      final bytesParche =
          List<int>.generate(300, (i) => (i * 11) % 233);
      final archivoOrigen = File('${tmp.path}/instalada.apk');
      await archivoOrigen.writeAsBytes(bytesOrigen);
      final puente = PuenteDoble();
      final delta = PuenteDeltaDoble(archivoOrigen.path);
      delta.bytesReconstruidos = bytesApk;
      final fuente = FuenteDoble(ofertaConParche(bytesParche));
      final telemetria = TelemetriaActualizacion(
        directorioRaiz: tmp,
        hashInstalacion: 'hash-r9',
        ahora: () => DateTime.utc(2026, 12, 3),
      );
      final c = ActualizadorControlador(
        fuente: fuente,
        puente: puente,
        puenteDelta: delta,
        telemetria: telemetria,
        raiz: () async => tmp,
        // La cota de producción es 60 s; el test la
        // acorta — el sondeo es de 700 ms reales.
        cotaEstancamientoAplicacion:
            const Duration(milliseconds: 100),
        crearDescargador: () => DescargadorActualizacion(
          cliente: MockClient.streaming((req, body) async {
            final esParche = req.url.toString().contains('parche');
            final datos = esParche ? bytesParche : bytesApk;
            return http.StreamedResponse(
              Stream.value(datos),
              200,
              contentLength: datos.length,
            );
          }),
        ),
      );
      final bajado = await c.descargarOReanudar();
      expect(bajado?.fase, FaseDescarga.parcheListo);
      // El servicio reporta «aplicando» con el % fijo
      // en 0,5 para siempre: sin la cota, el sondeo no
      // termina jamás (ni aplicando→terminal, ni
      // inactivas: el servicio dice estar vivo).
      delta.estadoReportado = 'aplicando';
      final e = await c
          .aplicarParche()
          .timeout(const Duration(seconds: 30));
      expect(delta.aplicaciones, 1);
      // Salió por el descarte del parche y la caída con
      // Wi-Fi bajó la completa: la release queda lista
      // por la vía de siempre, no colgada en aplicando.
      expect(e?.fase, FaseDescarga.lista);
      final persistido =
          await ActualizacionesRaiz.almacenEn(tmp, 'rel-9')
              .leerEstado();
      expect(persistido?.fase, FaseDescarga.lista);
    });
  });

  group('P3/P5 · la pantalla dice la etapa', () {
    const veredicto = VeredictoVersionGestion(
      estado: 'recomendada',
      instalada: '1.42.0',
      ultima: '1.43.0',
    );

    Widget envolver(Widget hijo) =>
        MaterialApp(home: Scaffold(body: hijo));

    testWidgets('trabajando en ofrecida: «Pidiendo el '
        'enlace…» junto a un indicador', (tester) async {
      // Oferta SIN parche: la vía completa de siempre,
      // cuyo botón es «Descargar actualización».
      final oferta = OfertaActualizacion(
        releaseId: 'rel-9',
        version: '1.43.0',
        versionCode: 43,
        tamanoBytes: bytesApk.length,
        sha256: shaDe(bytesApk),
        urlDescarga: 'https://example.test/app.apk',
        urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
        certificadoSha256: 'cert-bueno',
      );
      final fuente = FuenteQueSeCuelga(oferta);
      final c = ActualizadorControlador(
        fuente: fuente,
        puente: PuenteDoble(),
        telemetria: TelemetriaActualizacion(
            directorioRaiz: tmp, hashInstalacion: 'hash-r9'),
        raiz: () async => tmp,
      );
      await tester.pumpWidget(envolver(ActualizarAppScreen(
        controlador: c,
        veredicto: veredicto,
      )));
      // Espera a que el refresco pinte la oferta.
      for (var i = 0;
          i < 40 &&
              find
                  .text('Descargar actualización')
                  .evaluate()
                  .isEmpty;
          i++) {
        await tester.runAsync(
            () => Future<void>.delayed(
                const Duration(milliseconds: 250)));
        await tester.pump();
      }
      expect(find.text('Descargar actualización'), findsOneWidget);
      await tester.tap(find.text('Descargar actualización'));
      await tester.pump();
      // La pasada se cuelga en la fuente (segunda
      // llamada): la pantalla trabaja sobre `ofrecida`
      // y P3 le pone palabras + indicador.
      for (var i = 0;
          i < 20 &&
              find
                  .text('Pidiendo el enlace…')
                  .evaluate()
                  .isEmpty;
          i++) {
        await tester.runAsync(
            () => Future<void>.delayed(
                const Duration(milliseconds: 200)));
        await tester.pump();
      }
      expect(find.text('Pidiendo el enlace…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      // Desmontar cancela el sondeo de la pantalla.
      await tester.pumpWidget(envolver(const SizedBox()));
    });

    testWidgets('descargando el parche: etapa en '
        'palabras, Pausar y Cancelar operativos, y '
        'cancelar devuelve la oferta', (tester) async {
      // Canales que la evaluación de la vía ligera y
      // el refresco tocan (patrón de R8-UX): sin ellos
      // la pantalla no puede resolver la ligera.
      final mensajero = TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger;
      mensajero.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tmp.path,
      );
      mensajero.setMockMethodCallHandler(
        const MethodChannel('ironbody_gym/actualizador'),
        (call) async {
          if (call.method == 'infoInstalada') {
            return {
              'paquete': kPaqueteAppGestion,
              'versionCode': 41,
              'certificadoSha256': 'cert-bueno',
            };
          }
          return null;
        },
      );
      // El parche debe pasar la guarda de cordura de
      // la vía (§2.2.3): parche*4 <= APK*3. Con el APK
      // de juguete de 4096 B, el parche es de 3000 B.
      final bytesParche =
          List<int>.generate(3000, (i) => (i * 13) % 241);
      final archivoOrigen = File('${tmp.path}/instalada.apk');
      // El IO real del cuerpo de un testWidgets va en
      // runAsync: en la zona falsa no avanza.
      await tester
          .runAsync(() => archivoOrigen.writeAsBytes(bytesOrigen));
      final flujoParche = StreamController<List<int>>();
      final delta = PuenteDeltaDoble(archivoOrigen.path);
      delta.bytesReconstruidos = bytesApk;
      final c = ActualizadorControlador(
        fuente: FuenteDoble(ofertaConParche(bytesParche)),
        puente: PuenteDoble(),
        puenteDelta: delta,
        telemetria: TelemetriaActualizacion(
            directorioRaiz: tmp, hashInstalacion: 'hash-r9'),
        raiz: () async => tmp,
        crearDescargador: () => DescargadorActualizacion(
          cliente: MockClient.streaming((req, body) async {
            if (req.url.toString().contains('parche')) {
              return http.StreamedResponse(
                flujoParche.stream,
                200,
                headers: {'etag': 'etag-parche-9'},
              );
            }
            return http.StreamedResponse(
              Stream.value(bytesApk),
              200,
              contentLength: bytesApk.length,
            );
          }),
        ),
      );
      // La pasada arranca dentro de UN runAsync (no se
      // pueden solapar dos) y su futuro se guarda: el
      // motor y su IO viven en la zona real, no en la
      // falsa del test.
      Future<EstadoDescarga?>? pasada;
      await tester.runAsync(() async {
        pasada = c.descargarOReanudar();
        flujoParche.add(bytesParche.sublist(0, 1024));
        // Espera a que la fase descargando quede
        // persistida (la persistencia previa al primer
        // byte de P2 la deja en cuanto arranca la
        // pasada del parche).
        for (var i = 0; i < 100; i++) {
          final e = await ActualizacionesRaiz.almacenEn(tmp, 'rel-9')
              .leerEstado();
          if (e?.fase == FaseDescarga.descargando) return;
          await Future<void>.delayed(
              const Duration(milliseconds: 50));
        }
      });
      final previo = await tester.runAsync(
          () => ActualizacionesRaiz.almacenEn(tmp, 'rel-9')
              .leerEstado());
      expect(previo?.fase, FaseDescarga.descargando,
          reason: 'la pasada debió quedar en descargando '
              'por la vía parche');
      expect(previo?.via, ViaDescarga.parche);
      await tester.pumpWidget(envolver(ActualizarAppScreen(
        controlador: c,
        veredicto: veredicto,
      )));
      for (var i = 0;
          i < 40 && find.text('Cancelar').evaluate().isEmpty;
          i++) {
        await tester.runAsync(
            () => Future<void>.delayed(
                const Duration(milliseconds: 250)));
        await tester.pump();
      }
      // 1.47 (G147-02, variante A): el titular de fase
      // del héroe es «Descargando el parche» (antes de
      // la variante A: «Descargando la actualización
      // ligera…» en cuerpo secundario).
      expect(find.text('Descargando el parche'), findsOneWidget);
      expect(find.text('Pausar'), findsOneWidget);
      expect(find.text('Cancelar'), findsOneWidget);
      // Cancelar: el siguiente bloque despierta el
      // bucle, la pasada corta y el estado vuelve a
      // ofrecida con el parcial a salvo.
      // 1.47 (G147-02): la tarjeta héroe de la variante
      // A es más alta que la columna vieja y, en la
      // ventana de 600 dp del test, Cancelar queda bajo
      // el pliegue de la lista: se desplaza hasta él
      // antes de tocar, como haría el usuario.
      await tester.ensureVisible(find.text('Cancelar'));
      await tester.pump();
      await tester.tap(find.text('Cancelar'));
      await tester.pump();
      final persistido = await tester.runAsync(() async {
        flujoParche.add(bytesParche.sublist(1024, 2048));
        await flujoParche.close();
        await pasada!.timeout(const Duration(seconds: 20));
        return ActualizacionesRaiz.almacenEn(tmp, 'rel-9')
            .leerEstado();
      });
      expect(persistido?.fase, FaseDescarga.ofrecida);
      expect(persistido?.parcheDownloadedBytes, 1024);
      mensajero.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null);
      mensajero.setMockMethodCallHandler(
          const MethodChannel('ironbody_gym/actualizador'), null);
      await tester.pumpWidget(envolver(const SizedBox()));
    });
  });
}
