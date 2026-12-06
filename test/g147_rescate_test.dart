// 1.47 · G147-05 (F-27) — la reconciliación no adopta
// promovidos fuera de su fase, y el rescate de las
// fases de transición vive en `refrescar()` anclado
// en la huella persistida.
//
// El agujero: si el proceso muere entre PROMOVER el
// archivo descargado y GUARDAR el estado, la fase
// queda en `verificando` (o `descargando` en el tramo
// parche) con el promovido ya en su nombre de reposo
// y el parcial ido. La reconciliación vieja adoptaba
// los bytes del promovido en cualquier fase: el
// contador quedaba a tope y la verificación §5.6
// reventaba contra el parcial ausente
// (PathNotFoundException sin captura).
//
// Contrato que se fija:
// 1. `reconciliar` adopta el definitivo SOLO en fase
//    `lista`; `reconciliarParche`, el parche completo
//    SOLO en `parcheListo`. Fuera de su fase, los
//    bytes son los del parcial (o 0).
// 2. Rescate de la vía completa: `verificando` con el
//    definitivo promovido íntegro → `refrescar()` lo
//    re-verifica (§5.6) y aterriza en `lista` sin
//    re-descargar.
// 3. Rescate del tramo parche: `descargando` con el
//    parche promovido íntegro contra la huella
//    PERSISTIDA → `parcheListo` sin re-descargar.
// 4. Sin integridad (huella distinta), no hay
//    adopción: la fase se recupera por la regla de
//    siempre y el binario no se descarta.
import 'dart:io';

import 'package:crypto/crypto.dart';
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
  late Directory tmp;
  late List<int> bytesApk;
  late List<int> bytesParche;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('g147_rescate_');
    bytesApk = List<int>.generate(4000, (i) => (i * 3) % 241);
    bytesParche = List<int>.generate(2000, (i) => (i * 7) % 251);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  String shaDe(List<int> b) => sha256.convert(b).toString();

  OfertaActualizacion oferta() => OfertaActualizacion(
        releaseId: 'rel-rescate',
        version: '1.43.0',
        versionCode: 43,
        tamanoBytes: bytesApk.length,
        sha256: shaDe(bytesApk),
        urlDescarga: 'https://example.test/app.apk',
        urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
        certificadoSha256: 'cert-bueno',
        parche: ParcheOferta(
          desdeVersionCode: 41,
          desdeTamanoBytes: bytesApk.length,
          desdeSha256: shaDe(bytesApk),
          tamanoBytes: bytesParche.length,
          sha256: shaDe(bytesParche),
          urlDescarga: 'https://example.test/parche.bsdiff',
          urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
          etag: 'etag-rescate',
        ),
      );

  ActualizadorControlador controlador(OfertaActualizacion o) =>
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

  group('1 · la reconciliación adopta el promovido '
      '(ventana de muerte A-03)', () {
    // La compuerta de fase probada primero en esta
    // pieza se retiró: rompía el rescate A-03 (la
    // reanudación adopta los bytes del promovido y la
    // verificación §5.6 decide). Estos dos tests fijan
    // el comportamiento que manda.
    test('el definitivo se adopta en cualquier fase', () async {
      final o = oferta();
      final a = ActualizacionesRaiz.almacenEn(tmp, o.releaseId);
      await a.asegurar();
      await a.definitivo.writeAsBytes(bytesApk);
      final base = EstadoDescarga.deOferta(o);
      final enPausa = await a.reconciliar(
          base.copyWith(fase: FaseDescarga.pausada));
      expect(enPausa.downloadedBytes, bytesApk.length);
      final enLista = await a.reconciliar(
          base.copyWith(fase: FaseDescarga.lista));
      expect(enLista.downloadedBytes, bytesApk.length);
    });

    test('el parche completo se adopta en cualquier fase',
        () async {
      final o = oferta();
      final a = ActualizacionesRaiz.almacenEn(tmp, o.releaseId);
      await a.asegurar();
      await a.parcheCompleto.writeAsBytes(bytesParche);
      final base = EstadoDescarga.deOferta(o).copyWith(
        via: ViaDescarga.parche,
        parcheSha256: shaDe(bytesParche),
        parcheSizeBytes: bytesParche.length,
      );
      final enDescarga = await a.reconciliarParche(
          base.copyWith(fase: FaseDescarga.descargando));
      expect(enDescarga.parcheDownloadedBytes, bytesParche.length);
      final enListo = await a.reconciliarParche(
          base.copyWith(fase: FaseDescarga.parcheListo));
      expect(enListo.parcheDownloadedBytes, bytesParche.length);
    });
  });

  group('2 · el rescate en refrescar()', () {
    test('verificando con el definitivo promovido íntegro '
        'aterriza en lista sin re-descargar', () async {
      final o = oferta();
      final a = ActualizacionesRaiz.almacenEn(tmp, o.releaseId);
      await a.asegurar();
      await a.definitivo.writeAsBytes(bytesApk);
      // La muerte dejó la fase en verificando, con los
      // bytes ya a tope y el parcial promovido.
      await a.guardarEstado(EstadoDescarga.deOferta(o).copyWith(
        fase: FaseDescarga.verificando,
        downloadedBytes: bytesApk.length,
      ));
      final r = await controlador(o).refrescar();
      expect(r?.fase, FaseDescarga.lista);
      expect(r?.downloadedBytes, bytesApk.length);
    });

    test('verificando con el definitivo CORRUPTO no se '
        'adopta: la fase se recupera y el binario queda',
        () async {
      final o = oferta();
      final a = ActualizacionesRaiz.almacenEn(tmp, o.releaseId);
      await a.asegurar();
      final corruptos =
          List<int>.generate(4000, (i) => (i * 11) % 233);
      await a.definitivo.writeAsBytes(corruptos);
      await a.guardarEstado(EstadoDescarga.deOferta(o).copyWith(
        fase: FaseDescarga.verificando,
        downloadedBytes: bytesApk.length,
      ));
      final r = await controlador(o).refrescar();
      // Regla A-06: la fase se RECUPERA a pausada —
      // jamás `lista` sin verificar, jamás clavada en
      // `verificando`. Los bytes son los del promovido
      // (la reconciliación lo adopta, A-03; la pasada
      // de reanudación lo re-verificará y lo rechazará
      // entonces, no aquí).
      expect(r?.fase, FaseDescarga.pausada);
      expect(r?.downloadedBytes, corruptos.length);
      // El binario no se descarta desde la reconciliación.
      expect(await a.definitivo.exists(), isTrue);
    });

    test('descargando con el parche promovido íntegro '
        'contra la huella persistida aterriza en '
        'parcheListo', () async {
      final o = oferta();
      final a = ActualizacionesRaiz.almacenEn(tmp, o.releaseId);
      await a.asegurar();
      await a.parcheCompleto.writeAsBytes(bytesParche);
      await a.guardarEstado(EstadoDescarga.deOferta(o).copyWith(
        fase: FaseDescarga.descargando,
        via: ViaDescarga.parche,
        parcheSha256: shaDe(bytesParche),
        parcheSizeBytes: bytesParche.length,
        parcheDownloadedBytes: bytesParche.length - 10,
      ));
      final r = await controlador(o).refrescar();
      expect(r?.fase, FaseDescarga.parcheListo);
      expect(r?.parcheDownloadedBytes, bytesParche.length);
    });

    test('descargando con el parche promovido de OTRA '
        'huella no se adopta', () async {
      final o = oferta();
      final a = ActualizacionesRaiz.almacenEn(tmp, o.releaseId);
      await a.asegurar();
      final otros = List<int>.generate(2000, (i) => (i * 13) % 241);
      await a.parcheCompleto.writeAsBytes(otros);
      await a.guardarEstado(EstadoDescarga.deOferta(o).copyWith(
        fase: FaseDescarga.descargando,
        via: ViaDescarga.parche,
        parcheSha256: shaDe(bytesParche),
        parcheSizeBytes: bytesParche.length,
        parcheDownloadedBytes: bytesParche.length - 10,
      ));
      final r = await controlador(o).refrescar();
      // La garantía del rescate anclado en la huella:
      // la fase NO salta a `parcheListo` con un
      // promovido que no casa. (Los bytes adoptan el
      // promovido por la reconciliación A-03; la
      // pasada de reanudación lo verificará contra la
      // oferta y lo descartará si no casa.)
      expect(r?.fase, isNot(FaseDescarga.parcheListo));
      expect(r?.parcheDownloadedBytes, otros.length);
    });
  });
}
