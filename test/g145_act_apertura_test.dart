// test/g145_act_apertura_test.dart (Gestión 1.45)
//
// ACT-GEST-APERTURA (caza de campo de Jc sobre la 1.44:
// «Abrir la sección de actualizaciones demora
// muchísimo»): la puerta del menú de perfil esperaba la
// RPC del manifiesto (timeout de 30 s, fallo tragado)
// ANTES de navegar, y el «Estás al día» podía pintarse
// tras una comprobación que nunca respondió.
//
// Contrato que se fija:
// 1. `descubrir()` distingue «el servidor respondió»
//    (con oferta o sin ella) de «no respondió» — el
//    desenlace que la línea de estado de la pantalla
//    necesita para no mentir.
// 2. La pantalla pinta su contenido con el último
//    estado conocido sin esperar a la red, y la
//    comprobación de fondo fallida se DICE en la línea
//    de estado (en el entorno de test no hay sesión
//    staff: la comprobación no puede responder).
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_controlador.dart';
import 'package:ironbody_gym/actualizador_descarga.dart';
import 'package:ironbody_gym/actualizador_fuente.dart';
import 'package:ironbody_gym/actualizador_nativo.dart';
import 'package:ironbody_gym/actualizador_telemetria.dart';
import 'package:ironbody_gym/actualizador_verificacion.dart';
import 'package:ironbody_gym/ui/actualizar_app_screen.dart';

class PuenteDoble implements PuenteActualizador {
  @override
  Future<InfoApk?> infoInstalada() async => const InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: 41,
      certificadoSha256: 'cert-bueno');

  @override
  Future<InfoApk?> infoApk(String ruta) async => const InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: 43,
      certificadoSha256: 'cert-bueno');

  @override
  Future<bool> puedeInstalarPaquetes() async => true;

  @override
  Future<bool> abrirAjustesInstalacion() async => true;

  @override
  Future<int?> espacioLibreBytes(String ruta) async => 1 << 40;

  @override
  Future<bool> instalarApk(String ruta) async => true;

  @override
  Future<String> tipoRed() async => 'wifi';
}

void main() {
  late List<int> bytesApk;

  setUp(() {
    bytesApk = List<int>.generate(4000, (i) => (i * 3) % 241);
  });

  OfertaActualizacion oferta() => OfertaActualizacion(
        releaseId: 'rel-ux',
        version: '1.43.0',
        versionCode: 43,
        tamanoBytes: bytesApk.length,
        sha256: sha256.convert(bytesApk).toString(),
        urlDescarga: 'https://example.test/app.apk',
        urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
        certificadoSha256: 'cert-bueno',
      );

  group('descubrir(): el desenlace distinguido', () {
    FuenteActualizacionRemota remota(
            Future<Map<String, dynamic>?> Function() rpc,
            {bool sesion = true}) =>
        FuenteActualizacionRemota(
          rpc: (nombre, params) => rpc(),
          haySesion: () async => sesion,
          proveedorVersionCodeInstalado: () async => 106,
        );

    test('con oferta: respondio y la oferta parsea', () async {
      final r = remota(() async => {
            'actualizacion': oferta().toJson(),
          });
      final d = await r.descubrir();
      expect(d.respondio, isTrue);
      expect(d.oferta?.releaseId, 'rel-ux');
      // ofertaVigente sigue aplanando, como siempre.
      expect((await r.ofertaVigente())?.releaseId, 'rel-ux');
    });

    test('sin oferta pero con respuesta: respondio, oferta null',
        () async {
      final r = remota(() async => {'ok': true});
      final d = await r.descubrir();
      expect(d.respondio, isTrue);
      expect(d.oferta, isNull);
    });

    test('la RPC no produce mapa (timeout/red muda): no respondio',
        () async {
      final r = remota(() async => null);
      final d = await r.descubrir();
      expect(d.respondio, isFalse);
      expect(d.oferta, isNull);
    });

    test('sin sesión staff: no respondio y ni se llama a la RPC',
        () async {
      var llamadas = 0;
      final r = remota(() async {
        llamadas++;
        return {'ok': true};
      }, sesion: false);
      final d = await r.descubrir();
      expect(d.respondio, isFalse);
      expect(llamadas, 0);
    });
  });

  group('la pantalla pinta sin esperar a la red', () {
    late Directory tmp;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('g145_act_');
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    ActualizadorControlador controlador(OfertaActualizacion? o) =>
        ActualizadorControlador(
          fuente: FuenteActualizacionSimple(o),
          puente: PuenteDoble(),
          telemetria: TelemetriaActualizacion(
              directorioRaiz: tmp, hashInstalacion: 'hash'),
          raiz: () async => tmp,
          crearDescargador: () => DescargadorActualizacion(
            cliente: MockClient.streaming((req, body) async =>
                http.StreamedResponse(Stream.value(bytesApk), 200,
                    contentLength: bytesApk.length)),
          ),
        );

    /// Espera activa al estilo del arnés de la casa
    /// (gest_act_r7_ux): el refresco de la pantalla hace
    /// IO real que en la zona falsa de testWidgets solo
    /// avanza con runAsync; se sondea hasta que el
    /// texto esperado se pinta.
    Future<void> esperarTexto(
        WidgetTester tester, String texto) async {
      for (var i = 0;
          i < 40 && find.textContaining(texto).evaluate().isEmpty;
          i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 250)));
        await tester.pump();
      }
    }

    testWidgets(
        'con oferta conocida: el contenido se pinta y la '
        'comprobación fallida se dice', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: ActualizarAppScreen(controlador: controlador(oferta())),
      ));
      await esperarTexto(tester, 'Versión 1.43.0 disponible');
      expect(find.text('Versión 1.43.0 disponible'), findsOneWidget);
      await esperarTexto(tester, 'No se pudo comprobar ahora');
      // Sin sesión en el entorno de test, la
      // comprobación de fondo no puede responder: la
      // línea lo dice, con su Reintentar.
      expect(
          find.textContaining('No se pudo comprobar ahora'),
          findsOneWidget);
      expect(find.text('Reintentar'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'sin oferta conocida y sin comprobación respondida: '
        'el héroe NO afirma «Estás al día» y la línea dice '
        'que no se comprobó', (tester) async {
      // 1.47 (G147-01): hasta la 1.46 este test fijaba lo
      // contrario — el héroe pintaba «Estás al día» con lo
      // sabido aunque la comprobación jamás respondiera.
      // El alcance de la 1.47 manda un solo estado visual:
      // sin veredicto respondido, el héroe dice «Sin
      // comprobar todavía».
      await tester.pumpWidget(MaterialApp(
        home: ActualizarAppScreen(controlador: controlador(null)),
      ));
      await esperarTexto(tester, 'Sin comprobar todavía');
      expect(find.text('Sin comprobar todavía'), findsOneWidget);
      expect(find.text('Estás al día'), findsNothing);
      await esperarTexto(tester, 'No se pudo comprobar ahora');
      expect(
          find.textContaining('No se pudo comprobar ahora'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
