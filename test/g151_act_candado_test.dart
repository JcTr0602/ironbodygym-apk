// test/g151_act_candado_test.dart (Gestión 1.51)
// PORTE ACT: etapa 1 pieza 3 (M3B-D2-02/D2-03) + etapa 2
// cura 1 + etapa 3 pieza 3 de GymCuba 0.6.3, adaptadas.
// El candado por SHA de Gestión quemaba el parche ante
// CUALQUIER motivo, también los transitorios
// (errorAplicador / noLegible): un tropiezo del puente
// condenaba a la descarga completa de ~130 MB. Ahora:
// determinista quema a la primera; transitorio cuenta
// (pareja fallosAplicador + fallosAplicadorSha256, que
// viaja junta y sobrevive a sinTramoParche) y quema al
// segundo fallo limpio contra el mismo parche.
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
  int versionInstalada = 41;
  String certificado = 'cert-bueno';
  String red = 'datos';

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
  Future<int?> espacioLibreBytes(String ruta) async => 1 << 40;

  @override
  Future<bool> instalarApk(String ruta) async => true;

  @override
  Future<String> tipoRed() async => red;
}

class PuenteDeltaDoble implements PuenteDelta {
  PuenteDeltaDoble(this.rutaOrigen);

  final String rutaOrigen;
  bool arranca = true;
  List<int> bytesReconstruidos = const [];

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
    if (!arranca) return false;
    await File(rutaDestino).writeAsBytes(bytesReconstruidos);
    return true;
  }

  @override
  Future<ProgresoAplicacion> progresoAplicacion() async =>
      const ProgresoAplicacion(estado: 'terminada', porcentaje: 1);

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
  group('estado: la pareja de fallos del aplicador', () {
    EstadoDescarga base({
      int fallosAplicador = 0,
      String? fallosAplicadorSha256,
    }) =>
        EstadoDescarga(
          releaseId: 'rel-x',
          versionCode: 43,
          sizeBytes: 4000,
          downloadedBytes: 0,
          sha256: 'a' * 64,
          fase: FaseDescarga.ofrecida,
          via: ViaDescarga.parche,
          parcheSha256: 'c' * 64,
          parcheSizeBytes: 300,
          fallosAplicador: fallosAplicador,
          fallosAplicadorSha256: fallosAplicadorSha256,
        );

    test('sobrevive al JSON; el estado viejo parsea 0 / null', () {
      final e = base(fallosAplicador: 1, fallosAplicadorSha256: 'c' * 64);
      final vuelta = EstadoDescarga.fromJson(e.toJson());
      expect(vuelta, isNotNull);
      expect(vuelta!.fallosAplicador, 1);
      expect(vuelta.fallosAplicadorSha256, 'c' * 64);
      final viejo = Map<String, dynamic>.from(e.toJson())
        ..remove('fallos_aplicador')
        ..remove('fallos_aplicador_sha256');
      final parseado = EstadoDescarga.fromJson(viejo);
      expect(parseado, isNotNull);
      expect(parseado!.fallosAplicador, 0);
      expect(parseado.fallosAplicadorSha256, isNull);
    });

    test('la pareja viaja junta: sobrevive a sinTramoParche()', () {
      final e = base(fallosAplicador: 1, fallosAplicadorSha256: 'c' * 64);
      final limpio = e.sinTramoParche();
      expect(limpio.parcheSha256, isNull);
      expect(limpio.fallosAplicador, 1);
      expect(limpio.fallosAplicadorSha256, 'c' * 64);
    });

    test('el SHA de la pareja se limpia solo con su bandera', () {
      final e = base(fallosAplicador: 1, fallosAplicadorSha256: 'c' * 64);
      expect(e.copyWith().fallosAplicadorSha256, 'c' * 64);
      expect(
          e
              .copyWith(
                  fallosAplicador: 0, limpiarFallosAplicadorSha256: true)
              .fallosAplicadorSha256,
          isNull);
    });
  });

  group('controlador: el candado solo determinista', () {
    late Directory tmp;
    late List<int> bytesApk;
    late List<int> bytesOrigen;
    late List<int> bytesParche;
    late PuenteDoble puente;
    late PuenteDeltaDoble delta;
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

    ActualizadorControlador controlador() => ActualizadorControlador(
          fuente: fuente,
          puente: puente,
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

    AlmacenActualizacion almacen() =>
        ActualizacionesRaiz.almacenEn(tmp, 'rel-1');

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('g151_candado_');
      bytesApk = List<int>.generate(4096, (i) => (i * 7) % 251);
      bytesOrigen = List<int>.generate(3900, (i) => (i * 3) % 241);
      bytesParche = List<int>.generate(300, (i) => (i * 11) % 233);
      final archivoOrigen = File('${tmp.path}/instalada.apk');
      await archivoOrigen.writeAsBytes(bytesOrigen);
      puente = PuenteDoble();
      delta = PuenteDeltaDoble(archivoOrigen.path);
      delta.bytesReconstruidos = bytesApk;
      delta.arranca = false; // el aplicador no arranca: transitorio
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

    test('un fallo transitorio del aplicador NO quema el SHA; '
        'el segundo, sí', () async {
      final c = controlador();
      var e = await c.descargarOReanudar();
      expect(e?.fase, FaseDescarga.parcheListo);
      e = await c.aplicarParche();
      var persistido = await almacen().leerEstado();
      expect(persistido, isNotNull);
      expect(persistido!.parcheDescartadoSha256, isNull,
          reason: 'un tropiezo del aplicador no quema el parche');
      expect(persistido.fallosAplicador, 1);
      expect(persistido.fallosAplicadorSha256, shaDe(bytesParche));

      // Segundo ciclo contra el MISMO parche: la cuenta
      // sobrevive a la re-adopción (no se reinicia) y el
      // candado cae.
      e = await c.descargarOReanudar();
      expect(e?.fase, FaseDescarga.parcheListo);
      e = await c.aplicarParche();
      persistido = await almacen().leerEstado();
      expect(persistido!.fallosAplicador, 2);
      expect(persistido.parcheDescartadoSha256, shaDe(bytesParche));
    });
  });
}
