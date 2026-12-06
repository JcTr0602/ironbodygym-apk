// test/g147_descarte_test.dart — 1.47 · G147-04
// (A5-03/F-02): el descarte de la actualización NO
// borra la carpeta bajo un servicio nativo vivo.
//
// El controlador pide la cancelación y espera la
// parada REAL con cota (8 s): con el servicio aún
// «en_curso» al vencer la cota, la carpeta queda
// intacta (borrarla la resucitaba el servicio con un
// estado fantasma); cuando el servicio reporta la
// parada, el descarte sí borra.
import 'dart:io';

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

class PuenteDobleDescarte implements PuenteActualizador {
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
  TestWidgetsFlutterBinding.ensureInitialized();
  const canal = MethodChannel('ironbody_gym/actualizador');

  late Directory tmp;
  late String resultadoServicio;
  var cancelacionesPedidas = 0;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('g147_descarte_');
    resultadoServicio = 'en_curso';
    cancelacionesPedidas = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(canal, (call) async {
      switch (call.method) {
        case 'descargaNativaEstado':
          return <String, Object?>{
            'resultado': resultadoServicio,
            'bytes': 100,
            'total': 4000,
            'error': null,
            'motivoPausa': null,
          };
        case 'descargaNativaCancelar':
          cancelacionesPedidas++;
          return true;
        default:
          return null;
      }
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(canal, null);
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test(
      'con el servicio vivo al vencer la cota NO se borra; '
      'con la parada reportada, sí', () async {
    final oferta = OfertaActualizacion(
      releaseId: 'rel-109',
      version: '1.47.0',
      versionCode: 109,
      tamanoBytes: 4000,
      sha256: 'a' * 64,
      esObligatoria: false,
      urlDescarga: 'https://example.invalid/gestion.apk',
      urlExpiraEn: DateTime.now().toUtc().add(const Duration(hours: 1)),
      estadoRelease: EstadoReleaseRemoto.activa,
    );
    final almacen = ActualizacionesRaiz.almacenEn(tmp, oferta.releaseId);
    await almacen.asegurar();
    await almacen.parcial.writeAsBytes(List<int>.filled(100, 3));
    await almacen.guardarEstado(EstadoDescarga.deOferta(oferta)
        .copyWith(fase: FaseDescarga.descargando, downloadedBytes: 100));

    final c = ActualizadorControlador(
      fuente: FuenteActualizacionSimple(oferta),
      puente: PuenteDobleDescarte(),
      telemetria: TelemetriaActualizacion(
          directorioRaiz: tmp, hashInstalacion: 'hash'),
      raiz: () async => tmp,
      crearDescargador: () => DescargadorActualizacion(
        cliente: MockClient((_) async => http.Response('', 500)),
      ),
    );

    // Servicio que nunca para: la cota (8 s) vence y la
    // carpeta SOBREVIVE con su estado.
    await c.descartar();
    expect(cancelacionesPedidas, greaterThan(0),
        reason: 'la cancelación se pidió al nativo');
    expect(await almacen.directorio.exists(), isTrue,
        reason: 'bajo un servicio vivo no se borra nada');
    expect(await almacen.leerEstado(), isNotNull);

    // El servicio reporta la parada: ahora sí se borra.
    resultadoServicio = 'pausada';
    await c.descartar();
    expect(await almacen.directorio.exists(), isFalse,
        reason: 'con la parada real, el descarte borra');
  }, timeout: const Timeout(Duration(seconds: 60)));
}
