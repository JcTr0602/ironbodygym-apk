// test/g145_dis1_sin_espacio_test.dart (Gestión 1.45)
//
// DIS-1: el disco que se llena A MITAD de la aplicación
// del parche no es un parche corrupto. El aplicador
// nativo distingue el ENOSPC y reporta el desenlace
// «sin_espacio»; el controlador lo propaga como error
// tipado propio — sin descartar el parche (su SHA no
// queda marcado) y sin caer a la vía completa, que
// necesitaría aún más sitio. El error genérico del
// aplicador sigue el camino de siempre (descarte +
// completa), probado por contraste.
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:ironbody_gym/actualizador_nativo.dart';
import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_controlador.dart';
import 'package:ironbody_gym/actualizador_descarga.dart';
import 'package:ironbody_gym/actualizador_estado.dart';
import 'package:ironbody_gym/actualizador_fuente.dart';
import 'package:ironbody_gym/actualizador_telemetria.dart';
import 'package:ironbody_gym/actualizador_verificacion.dart';

String shaDe(List<int> bytes) => sha256.convert(bytes).toString();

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

/// El doble del aplicador: reporta el estado y el error
/// que el test le dicta (la forma real del canal: el
/// mensaje del ErrorParche nativo viaja en `error`).
class PuenteDeltaDoble implements PuenteDelta {
  PuenteDeltaDoble(this.rutaOrigen);

  final String rutaOrigen;
  List<int> bytesReconstruidos = const [];
  String estadoReportado = 'terminada';
  String? errorReportado;
  int aplicaciones = 0;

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
    aplicaciones++;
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
        error: errorReportado,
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

void main() {
  late Directory tmp;
  late List<int> bytesApk;
  late List<int> bytesOrigen;
  late List<int> bytesParche;
  late PuenteDoble puente;
  late PuenteDeltaDoble delta;
  late FuenteDoble fuente;
  late TelemetriaActualizacion telemetria;

  OfertaActualizacion ofertaDe() {
    return OfertaActualizacion(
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
  }

  ActualizadorControlador controlador() {
    final mapa = {
      'https://example.test/app.apk': bytesApk,
      'https://example.test/parche.bsdiff': bytesParche,
    };
    return ActualizadorControlador(
      fuente: fuente,
      puente: puente,
      puenteDelta: delta,
      telemetria: telemetria,
      raiz: () async => tmp,
      crearDescargador: () => DescargadorActualizacion(
        cliente: MockClient.streaming((req, body) async {
          final datos = mapa[req.url.toString()] ?? const <int>[];
          return http.StreamedResponse(
            Stream.value(datos),
            200,
            contentLength: datos.length,
          );
        }),
      ),
    );
  }

  AlmacenActualizacion almacen() =>
      ActualizacionesRaiz.almacenEn(tmp, 'rel-1');

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('g145_dis1_');
    bytesApk = List<int>.generate(4096, (i) => (i * 7) % 251);
    bytesOrigen = List<int>.generate(3900, (i) => (i * 3) % 241);
    bytesParche = List<int>.generate(300, (i) => (i * 11) % 233);
    final archivoOrigen = File('${tmp.path}/instalada.apk');
    await archivoOrigen.writeAsBytes(bytesOrigen);
    puente = PuenteDoble();
    delta = PuenteDeltaDoble(archivoOrigen.path);
    delta.bytesReconstruidos = bytesApk;
    fuente = FuenteDoble(ofertaDe());
    telemetria = TelemetriaActualizacion(
      directorioRaiz: tmp,
      hashInstalacion: 'hash-test',
      ahora: () => DateTime.utc(2026, 12, 5),
    );
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test(
      'DIS-1: ENOSPC aplicando → error tipado sin_espacio, '
      'sin descarte del parche ni vía completa', () async {
    final c = controlador();
    final listo = await c.descargarOReanudar();
    expect(listo?.fase, FaseDescarga.parcheListo);

    delta.estadoReportado = 'error';
    delta.errorReportado = 'sin_espacio';
    final e = await c.aplicarParche();

    expect(e?.fase, FaseDescarga.error);
    expect(e?.ultimoError, 'sin_espacio');
    // El parche NO queda marcado como descartado y su
    // archivo sigue en disco: liberado el sitio, el
    // reintento reaplica el mismo parche.
    expect(e?.parcheDescartadoSha256, isNull);
    expect(await almacen().parcheCompleto.exists(), isTrue);
    expect(e?.via, ViaDescarga.parche);
  });

  test(
      'contraste: el error genérico del aplicador sigue '
      'descartando el parche y cayendo a la completa',
      () async {
    final c = controlador();
    await c.descargarOReanudar();

    delta.estadoReportado = 'error';
    delta.errorReportado = 'error_aplicador';
    final e = await c.aplicarParche();

    expect(e?.parcheDescartadoSha256, shaDe(bytesParche));
    expect(e?.via, ViaDescarga.completa);
    // En wifi el descarte encadena la completa, que con
    // el doble servido termina en lista.
    expect(e?.fase, FaseDescarga.lista);
  });
}
