// test/g151_act_ilegible_test.dart (Gestión 1.51)
// PORTE ACT: pieza 8 (V-06/V-08) + etapa 2 cura 3 +
// nota N-4 de GymCuba 0.6.3, adaptadas a Gestión.
// Un fallo de verificación ILEGIBLE (transitorio de
// lectura) quemaba el candidato en las dos vías de
// Gestión: la completa borraba el parcial entero y la
// del parche descartaba por verificacionReconstruido.
// Ahora: completa → pausada sin borrar; reconstruido →
// parcheListo sin descarte. Y el verificador: un puerto
// que lanza degrada a ilegible, y la rendija N-4
// (instalada ilegible + manifiesto sin certificado) sale
// ilegible, no certificado determinista.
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

String shaDe(List<int> bytes) => sha256.convert(bytes).toString();

class PuertoQueLanza implements PuertoInfoApk {
  @override
  Future<InfoApk?> infoApk(String ruta) async =>
      throw const FileSystemException('canal caído');

  @override
  Future<InfoApk?> infoInstalada() async =>
      throw const FileSystemException('canal caído');
}

class PuertoSinInstalada implements PuertoInfoApk {
  PuertoSinInstalada(this.apk);
  final InfoApk? apk;

  @override
  Future<InfoApk?> infoApk(String ruta) async => apk;

  @override
  Future<InfoApk?> infoInstalada() async => null;
}

class PuenteDoble implements PuenteActualizador {
  @override
  Future<InfoApk?> infoInstalada() async => const InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: 41,
      certificadoSha256: 'cert-bueno');

  @override
  Future<InfoApk?> infoApk(String ruta) async => null; // ilegible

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

class PuenteDeltaDoble implements PuenteDelta {
  PuenteDeltaDoble(this.rutaOrigen, this.bytesReconstruidos);
  final String rutaOrigen;
  final List<int> bytesReconstruidos;

  @override
  Future<RutaApkInstalada?> rutaApkInstalada() async =>
      RutaApkInstalada(ruta: rutaOrigen, haySplits: false);

  @override
  Future<bool> aplicarParche({
    required String rutaOrigen,
    required String rutaParche,
    required String rutaDestino,
    required int tamanoDestinoBytes,
  }) async {
    await File(rutaDestino).writeAsBytes(bytesReconstruidos);
    return true;
  }

  @override
  Future<ProgresoAplicacion> progresoAplicacion() async =>
      ProgresoAplicacion(estado: 'terminada', porcentaje: 1);

  @override
  Future<void> cancelarAplicacion() async {}
}

class FuenteDoble implements FuenteActualizacion {
  FuenteDoble(this.oferta);
  OfertaActualizacion? oferta;

  @override
  Future<OfertaActualizacion?> ofertaVigente() async => oferta;

  @override
  Future<OfertaActualizacion?> renovarUrl(
          OfertaActualizacion pedida) async =>
      oferta;

  @override
  Future<EstadoReleaseRemoto> estadoRemoto(String releaseId) async =>
      EstadoReleaseRemoto.desconocido;
}

void main() {
  group('verificador: puerto que lanza y rendija N-4', () {
    late Directory tmp;
    late List<int> bytesApk;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('g151_ileg_');
      bytesApk = List<int>.generate(4096, (i) => (i * 7) % 251);
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    OfertaActualizacion oferta({bool conCert = true}) =>
        OfertaActualizacion(
          releaseId: 'rel-1',
          version: '1.1.0',
          versionCode: 43,
          tamanoBytes: bytesApk.length,
          sha256: shaDe(bytesApk),
          urlDescarga: 'https://example.test/app.apk',
          urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
          certificadoSha256: conCert ? 'cert-bueno' : null,
        );

    test('un puerto que lanza da ilegible tipado, no excepción',
        () async {
      final f = File('${tmp.path}/app.apk');
      await f.writeAsBytes(bytesApk);
      final v = VerificadorActualizacion(puerto: PuertoQueLanza());
      final r = await v.verificar(
          archivo: f, oferta: oferta(), versionCodeInstalado: 41);
      expect(r.ok, isFalse);
      expect(r.fallo, FalloVerificacion.ilegible);
    });

    test('N-4: instalada ilegible + manifiesto sin certificado '
        '= ilegible, no certificado', () async {
      final f = File('${tmp.path}/app.apk');
      await f.writeAsBytes(bytesApk);
      final v = VerificadorActualizacion(
          puerto: PuertoSinInstalada(const InfoApk(
              paquete: kPaqueteAppGestion,
              versionCode: 43,
              certificadoSha256: 'cert-bueno')));
      final r = await v.verificar(
          archivo: f,
          oferta: oferta(conCert: false),
          versionCodeInstalado: 41);
      expect(r.ok, isFalse);
      expect(r.fallo, FalloVerificacion.ilegible);
    });
  });

  group('controlador: el ilegible no quema en ninguna vía', () {
    late Directory tmp;
    late List<int> bytesApk;
    late List<int> bytesOrigen;
    late List<int> bytesParche;
    late FuenteDoble fuente;
    late TelemetriaActualizacion telemetria;
    late PuenteDeltaDoble delta;

    OfertaActualizacion ofertaDe({bool conParche = true}) =>
        OfertaActualizacion(
          releaseId: 'rel-1',
          version: '1.1.0',
          versionCode: 43,
          tamanoBytes: bytesApk.length,
          sha256: shaDe(bytesApk),
          urlDescarga: 'https://example.test/app.apk',
          urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
          certificadoSha256: 'cert-bueno',
          parche: !conParche
              ? null
              : ParcheOferta(
                  desdeVersionCode: 41,
                  desdeTamanoBytes: bytesOrigen.length,
                  desdeSha256: shaDe(bytesOrigen),
                  tamanoBytes: bytesParche.length,
                  sha256: shaDe(bytesParche),
                  urlDescarga: 'https://example.test/parche.bsdiff',
                  urlExpiraEn:
                      DateTime.now().add(const Duration(hours: 1)),
                  etag: 'etag-parche-1',
                ),
        );

    ActualizadorControlador controlador() => ActualizadorControlador(
          fuente: fuente,
          puente: PuenteDoble(),
          puenteDelta: delta,
          telemetria: telemetria,
          raiz: () async => tmp,
          crearDescargador: () => DescargadorActualizacion(
            cliente: MockClient.streaming((req, body) async {
              final datos = req.url.toString().endsWith('parche.bsdiff')
                  ? bytesParche
                  : bytesApk;
              return http.StreamedResponse(Stream.value(datos), 200,
                  contentLength: datos.length);
            }),
          ),
        );

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('g151_ileg_ctrl_');
      bytesApk = List<int>.generate(4096, (i) => (i * 7) % 251);
      bytesOrigen = List<int>.generate(3900, (i) => (i * 3) % 241);
      bytesParche = List<int>.generate(300, (i) => (i * 11) % 233);
      final archivoOrigen = File('${tmp.path}/instalada.apk');
      await archivoOrigen.writeAsBytes(bytesOrigen);
      delta = PuenteDeltaDoble(archivoOrigen.path, bytesApk);
      fuente = FuenteDoble(ofertaDe());
      telemetria = TelemetriaActualizacion(
        directorioRaiz: tmp,
        hashInstalacion: 'hash-test',
        ahora: () => DateTime.utc(2026, 12, 2),
      );
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('vía completa: ilegible → pausada, parcial ENTERO',
        () async {
      fuente.oferta = ofertaDe(conParche: false);
      final c = controlador();
      final e = await c.descargarOReanudar();
      expect(e?.fase, FaseDescarga.pausada);
      expect(e?.ultimoError, 'verificacion_ilegible');
      final a = ActualizacionesRaiz.almacenEn(tmp, 'rel-1');
      expect(await a.parcial.exists(), isTrue,
          reason: 'el candidato no se borra por un tropiezo');
      expect(e?.downloadedBytes, bytesApk.length);
    });

    test('vía parche: ilegible del reconstruido → parcheListo, '
        'sin descarte ni SHA quemado', () async {
      final c = controlador();
      var e = await c.descargarOReanudar();
      expect(e?.fase, FaseDescarga.parcheListo);
      e = await c.aplicarParche();
      expect(e?.fase, FaseDescarga.parcheListo);
      expect(e?.ultimoError, 'verificacion_ilegible');
      expect(e?.parcheDescartadoSha256, isNull);
      final a = ActualizacionesRaiz.almacenEn(tmp, 'rel-1');
      expect(await a.parcheCompleto.exists(), isTrue);
    });
  });
}
