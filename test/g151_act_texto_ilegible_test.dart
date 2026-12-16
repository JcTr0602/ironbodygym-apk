// test/g151_act_texto_ilegible_test.dart (Gestión 1.51)
// PORTE ACT: etapa 2 cura 4 + etapa 3 pieza 4 de GymCuba
// 0.6.3, adaptadas. El `verificacion_ilegible` caía en
// Gestión en el texto de corrupción («el archivo que
// llegó no coincide con lo que se publicó») y las fases
// que el controlador SÍ emite tras la cura del ilegible
// (pausada / parcheListo) no decían la causa. Ahora cada
// fase pinta su texto honesto: no se pudo comprobar, lo
// bajado sigue entero y se re-comprueba sin re-bajar.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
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

class PuenteDoble implements PuenteActualizador {
  @override
  Future<InfoApk?> infoInstalada() async => const InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: 108,
      certificadoSha256: 'cert-bueno');

  @override
  Future<InfoApk?> infoApk(String ruta) async => const InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: 109,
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
  // El parche «en reposo»: bytes reales y su huella, para
  // que la reconciliación de la pantalla lo dé por íntegro
  // y la fase sembrada sobreviva al refresco.
  final bytesParche = List<int>.filled(4000, 7);
  String shaParche() => sha256.convert(bytesParche).toString();

  OfertaActualizacion oferta() => OfertaActualizacion(
        releaseId: 'rel-151',
        version: '1.51.0',
        versionCode: 109,
        tamanoBytes: 100 * 1024 * 1024,
        sha256: 'a' * 64,
        urlDescarga: 'https://example.invalid/gestion.apk',
        urlExpiraEn: DateTime.now().toUtc().add(const Duration(hours: 1)),
        estadoRelease: EstadoReleaseRemoto.activa,
        parche: ParcheOferta(
          desdeVersionCode: 108,
          desdeTamanoBytes: 90 * 1024 * 1024,
          desdeSha256: 'c' * 64,
          tamanoBytes: 4000,
          sha256: shaParche(),
          urlDescarga: 'https://example.invalid/parche.bin',
          urlExpiraEn:
              DateTime.now().toUtc().add(const Duration(hours: 1)),
        ),
      );

  Future<void> montar(
    WidgetTester tester, {
    required FaseDescarga fase,
    required Directory tmp,
    required OfertaActualizacion oferta,
  }) async {
    late final ActualizadorControlador controlador;
    await tester.runAsync(() async {
      final almacen =
          ActualizacionesRaiz.almacenEn(tmp, oferta.releaseId);
      await almacen.asegurar();
      await almacen.parcheCompleto.writeAsBytes(bytesParche);
      await almacen.guardarEstado(EstadoDescarga.deOferta(oferta)
          .copyWith(
        fase: fase,
        via: ViaDescarga.parche,
        parcheSizeBytes: 4000,
        parcheSha256: shaParche(),
        parcheDownloadedBytes: 4000,
        downloadedBytes: 2000,
        ultimoError: 'verificacion_ilegible',
      ));
      controlador = ActualizadorControlador(
        fuente: FuenteActualizacionSimple(oferta),
        puente: PuenteDoble(),
        telemetria: TelemetriaActualizacion(
            directorioRaiz: tmp, hashInstalacion: 'hash'),
        raiz: () async => tmp,
        crearDescargador: () => DescargadorActualizacion(
          cliente:
              MockClient((_) async => http.Response('', 500)),
        ),
      );
    });
    await tester.pumpWidget(MaterialApp(
      home: ActualizarAppScreen(
        controlador: controlador,
        descubrirOferta: () async =>
            (oferta: oferta, respondio: true),
        alimentarSesion: (_) async {},
      ),
    ));
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      if (find
              .textContaining('No se pudo comprobar')
              .evaluate()
              .isNotEmpty ||
          find
              .textContaining('La comprobación anterior')
              .evaluate()
              .isNotEmpty) {
        break;
      }
    }
  }

  Future<void> cerrar(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 25));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  testWidgets('pausada por ilegible: la causa se dice, sin '
      'texto de corrupción', (tester) async {
    // La E/S real va dentro de runAsync (zona falsa:
    // un await de disco ahí no completa jamás).
    late final Directory tmp;
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('g151_txtileg_');
    });
    final o = oferta();
    await montar(tester, fase: FaseDescarga.pausada, tmp: tmp, oferta: o);
    expect(find.textContaining('No se pudo comprobar lo bajado'),
        findsOneWidget);
    expect(find.textContaining('no coincide con lo que se publicó'),
        findsNothing);
    await cerrar(tester);
  });

  testWidgets('parcheListo tras ilegible: la causa se dice',
      (tester) async {
    late final Directory tmp;
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('g151_txtileg2_');
    });
    final o = oferta();
    await montar(tester,
        fase: FaseDescarga.parcheListo, tmp: tmp, oferta: o);
    expect(find.textContaining('La comprobación anterior no se pudo'),
        findsOneWidget);
    await cerrar(tester);
  });
}
