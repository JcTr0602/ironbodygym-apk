// test/g151_act_sha_origen_test.dart (Gestión 1.51)
// PORTE ACT: pieza 3 (M3B-D2-08) de GymCuba 0.6.3,
// adaptada. En Gestión, un motivoNoLigera persistido
// vetaba la vía ligera en TODA pasada posterior
// (_decidirVia devolvía completa sin re-evaluar): un
// `sha_origen` de cuando el teléfono llevaba otra build
// seguía mandando tras reinstalar el APK correcto. Ahora
// sha_origen (y no_legible/sin_espacio) caducan: la
// pre-validación se repite y, si pasa, la adopción
// limpia el motivo viejo.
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

class PuenteDeltaDoble implements PuenteDelta {
  PuenteDeltaDoble(this.rutaOrigen);
  final String rutaOrigen;

  @override
  Future<RutaApkInstalada?> rutaApkInstalada() async =>
      RutaApkInstalada(ruta: rutaOrigen, haySplits: false);

  @override
  Future<bool> aplicarParche({
    required String rutaOrigen,
    required String rutaParche,
    required String rutaDestino,
    required int tamanoDestinoBytes,
  }) async =>
      true;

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
  late Directory tmp;
  late List<int> bytesApk;
  late List<int> bytesOrigen;
  late List<int> bytesParche;
  late FuenteDoble fuente;
  late TelemetriaActualizacion telemetria;

  OfertaActualizacion ofertaDe() => OfertaActualizacion(
        releaseId: 'rel-1',
        version: '1.1.0',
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
          etag: 'etag-parche-1',
        ),
      );

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('g151_shaorigen_');
    bytesApk = List<int>.generate(4096, (i) => (i * 7) % 251);
    bytesOrigen = List<int>.generate(3900, (i) => (i * 3) % 241);
    bytesParche = List<int>.generate(300, (i) => (i * 11) % 233);
    final archivoOrigen = File('${tmp.path}/instalada.apk');
    await archivoOrigen.writeAsBytes(bytesOrigen);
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

  test('un sha_origen persistido NO veta la ligera si el '
      'origen ya es el bueno, y la adopción limpia el motivo',
      () async {
    final oferta = ofertaDe();
    final almacen = ActualizacionesRaiz.almacenEn(tmp, 'rel-1');
    // El teléfono quedó con el motivo de una build
    // anterior; el APK instalado YA es el origen bueno
    // (el doble del puente delta apunta a bytesOrigen).
    await almacen.guardarEstado(EstadoDescarga.deOferta(oferta)
        .copyWith(motivoNoLigera: MotivoDelta.shaOrigen));

    final c = ActualizadorControlador(
      fuente: fuente,
      puente: PuenteDoble(),
      puenteDelta: PuenteDeltaDoble('${tmp.path}/instalada.apk'),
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
    final e = await c.descargarOReanudar();
    expect(e?.via, ViaDescarga.parche,
        reason: 'el motivo caducado no debe vetar la ligera');
    expect(e?.fase, FaseDescarga.parcheListo);
    final persistido = await almacen.leerEstado();
    expect(persistido?.motivoNoLigera, isNull,
        reason: 'la adopción limpia el motivo curado');
  });

  test('un motivo estructural (splits) SÍ sigue vetando sin '
      're-evaluar', () async {
    final oferta = ofertaDe();
    final almacen = ActualizacionesRaiz.almacenEn(tmp, 'rel-1');
    await almacen.guardarEstado(EstadoDescarga.deOferta(oferta)
        .copyWith(motivoNoLigera: MotivoDelta.splits));
    final c = ActualizadorControlador(
      fuente: fuente,
      puente: PuenteDoble(),
      puenteDelta: PuenteDeltaDoble('${tmp.path}/instalada.apk'),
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
    final e = await c.descargarOReanudar();
    expect(e?.via, ViaDescarga.completa);
    final persistido = await almacen.leerEstado();
    expect(persistido?.motivoNoLigera, MotivoDelta.splits);
  });
}
