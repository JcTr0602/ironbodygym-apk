// test/gest_act_r10_yunque143_test.dart (Gestion)
// YUNQUE DE LA 1.43 — correcciones adjudicadas de los
// carriles A y C contra el actualizador y el filtro
// «Sin móvil»:
// A-01 · la revocación es fail-closed al instalar: si
//        el estado vivo no se puede confirmar
//        (`desconocido`), NO se instala — y lo
//        descargado NO se descarta.
// A-02 · el candado del motor se libera aunque la
//        reconciliación inicial lance: la pasada
//        siguiente no muere en `ya_en_curso`.
// A-03 · muerte entre promover el parche y persistir
//        `parcheListo`: la reanudación lee la huella
//        del parche COMPLETO y llega a `parcheListo`
//        sin excepción y sin borrar el bueno.
// A-04 · la cota de estancamiento P4 CANCELA la
//        aplicación nativa antes de descartar.
// A-06 · una fase `verificando` persistida sin
//        operación activa se recupera a `pausada`
//        al refrescar (no queda clavada).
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

class PuenteContador implements PuenteActualizador {
  int versionInstalada = 41;
  int instalaciones = 0;

  @override
  Future<InfoApk?> infoInstalada() async => InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: versionInstalada,
      certificadoSha256: 'cert-bueno');

  @override
  Future<InfoApk?> infoApk(String ruta) async => InfoApk(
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
  Future<bool> instalarApk(String ruta) async {
    instalaciones++;
    return true;
  }

  @override
  Future<String> tipoRed() async => 'wifi';
}

class DeltaContador implements PuenteDelta {
  DeltaContador(this.rutaOrigen);

  final String rutaOrigen;
  List<int> bytesReconstruidos = const [];
  String estadoReportado = 'terminada';
  int aplicaciones = 0;
  int cancelaciones = 0;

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
      );

  @override
  Future<void> cancelarAplicacion() async {
    cancelaciones++;
  }
}

class FuenteRemota implements FuenteActualizacion {
  FuenteRemota(this.oferta, this.remoto);
  OfertaActualizacion? oferta;
  EstadoReleaseRemoto remoto;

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
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late List<int> bytesApk;
  late List<int> bytesOrigen;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('act_r10_');
    bytesApk = List<int>.generate(4096, (i) => (i * 7) % 251);
    bytesOrigen = List<int>.generate(3900, (i) => (i * 3) % 241);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  OfertaActualizacion ofertaConParche(List<int> bytesParche) {
    return OfertaActualizacion(
      releaseId: 'rel-10',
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
        etag: 'etag-parche-10',
      ),
    );
  }

  OfertaActualizacion ofertaSimple() => OfertaActualizacion(
        releaseId: 'rel-10',
        version: '1.43.0',
        versionCode: 43,
        tamanoBytes: bytesApk.length,
        sha256: shaDe(bytesApk),
        urlDescarga: 'https://example.test/app.apk',
        urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
        certificadoSha256: 'cert-bueno',
      );

  ActualizadorControlador controlador({
    required FuenteActualizacion fuente,
    required PuenteContador puente,
    PuenteDelta? delta,
    Duration cota = const Duration(seconds: 60),
    List<int>? bytesParche,
  }) {
    return ActualizadorControlador(
      fuente: fuente,
      puente: puente,
      puenteDelta: delta,
      telemetria: TelemetriaActualizacion(
        directorioRaiz: tmp,
        hashInstalacion: 'hash-r10',
        ahora: () => DateTime.utc(2026, 12, 3),
      ),
      raiz: () async => tmp,
      cotaEstancamientoAplicacion: cota,
      crearDescargador: () => DescargadorActualizacion(
        cliente: MockClient.streaming((req, body) async {
          // Por URL, como en R9: la ligera sirve los
          // bytes del parche con su etag; la completa,
          // los del APK.
          final esParche = req.url.toString().contains('parche');
          final datos = esParche ? (bytesParche ?? bytesApk) : bytesApk;
          return http.StreamedResponse(
            Stream.value(datos),
            200,
            contentLength: datos.length,
            headers: esParche ? {'etag': 'etag-parche-10'} : const {},
          );
        }),
      ),
    );
  }

  group('A-01 · instalar con el estado vivo sin confirmar', () {
    Future<AlmacenActualizacion> almacenListo(
        OfertaActualizacion oferta) async {
      final a = ActualizacionesRaiz.almacenEn(tmp, 'rel-10');
      await a.asegurar();
      await a.definitivo.writeAsBytes(bytesApk);
      await a.guardarEstado(EstadoDescarga.deOferta(oferta)
          .copyWith(
              fase: FaseDescarga.lista,
              downloadedBytes: bytesApk.length));
      return a;
    }

    test('desconocido: NO instala y NO descarta lo verificado',
        () async {
      final oferta = ofertaSimple();
      final a = await almacenListo(oferta);
      final puente = PuenteContador();
      final c = controlador(
        fuente: FuenteRemota(oferta, EstadoReleaseRemoto.desconocido),
        puente: puente,
      );
      final r = await c.instalar();
      // 1.44 (§G): el resultado es sinConfirmar, no el
      // error genérico — el instalador nunca se intentó
      // abrir y la pantalla lo dice tal cual.
      expect(r, ResultadoInstalacion.sinConfirmar);
      expect(puente.instalaciones, 0,
          reason: 'sin confirmación viva no se abre el instalador');
      expect(await a.definitivo.exists(), isTrue,
          reason: 'fail-closed sin destruir: lo verificado se conserva');
      final estado = await a.leerEstado();
      expect(estado?.fase, FaseDescarga.lista);
    });

    test('activa confirmada: instala (control positivo)', () async {
      final oferta = ofertaSimple();
      await almacenListo(oferta);
      final puente = PuenteContador();
      final c = controlador(
        fuente: FuenteRemota(oferta, EstadoReleaseRemoto.activa),
        puente: puente,
      );
      final r = await c.instalar();
      expect(r, ResultadoInstalacion.instaladorAbierto);
      expect(puente.instalaciones, 1);
    });
  });

  group('A-02 · el candado del motor sobrevive a una '
      'reconciliación que lanza', () {
    test('la pasada siguiente no muere en ya_en_curso', () async {
      final bytesParche =
          List<int>.generate(300, (i) => (i * 11) % 233);
      final oferta = ofertaConParche(bytesParche);
      final a = ActualizacionesRaiz.almacenEn(tmp, 'rel-10');
      await a.asegurar();
      await a.guardarEstado(EstadoDescarga.deOferta(oferta));
      // El «parcial» como DIRECTORIO: la reconciliación
      // lo ve existir y su length() lanza — el fallo de
      // E/S transitorio del hallazgo.
      await Directory(a.parcheParcial.path).create();
      final cliente = MockClient.streaming((req, body) async {
        return http.StreamedResponse(
          Stream.value(bytesParche),
          200,
          headers: {'etag': 'etag-parche-10'},
        );
      });
      final d = DescargadorActualizacion(cliente: cliente);
      try {
        await d.descargarParche(
          almacen: a,
          estado: (await a.leerEstado())!,
          oferta: oferta,
          renovarUrl: (o) async => o,
          bytesDestinoScratch: bytesApk.length,
          margenEspacioBytes: 1024,
        );
      } catch (_) {
        // La excepción puede subir: lo que no puede es
        // dejar el candado puesto.
      }
      await Directory(a.parcheParcial.path).delete();
      final r = await d.descargarParche(
        almacen: a,
        estado: (await a.leerEstado())!,
        oferta: oferta,
        renovarUrl: (o) async => o,
        bytesDestinoScratch: bytesApk.length,
        margenEspacioBytes: 1024,
      );
      expect(r.detalle, isNot('ya_en_curso'),
          reason: 'el candado quedó puesto tras el fallo');
      expect(r.completa, isTrue);
    });
  });

  group('A-03 · muerte entre promover el parche y '
      'persistir parcheListo', () {
    test('la reanudación verifica el COMPLETO y llega a '
        'parcheListo sin borrarlo', () async {
      final bytesParche =
          List<int>.generate(300, (i) => (i * 11) % 233);
      final oferta = ofertaConParche(bytesParche);
      final archivoOrigen = File('${tmp.path}/instalada.apk');
      await archivoOrigen.writeAsBytes(bytesOrigen);
      final a = ActualizacionesRaiz.almacenEn(tmp, 'rel-10');
      await a.asegurar();
      // El mundo tal como lo dejó la muerte: el parche
      // ya promovido a completo, el estado aún en
      // `descargando` con los bytes del tramo a medias
      // en el contador (la reconciliación los adopta).
      await a.parcheCompleto.writeAsBytes(bytesParche);
      await a.guardarEstado(EstadoDescarga.deOferta(oferta)
          .copyWith(fase: FaseDescarga.descargando));
      final delta = DeltaContador(archivoOrigen.path);
      final c = controlador(
        fuente: FuenteRemota(oferta, EstadoReleaseRemoto.activa),
        puente: PuenteContador(),
        delta: delta,
      );
      final e = await c.descargarOReanudar();
      expect(e?.fase, FaseDescarga.parcheListo);
      expect(await a.parcheCompleto.exists(), isTrue,
          reason: 'la promoción no se repite sobre el bueno');
      expect(await a.parcheCompleto.readAsBytes(), bytesParche);
    });
  });

  group('A-04 · la cota P4 cancela la aplicación nativa', () {
    test('al descartar por estancamiento, el servicio '
        'recibe la cancelación', () async {
      final bytesParche =
          List<int>.generate(300, (i) => (i * 11) % 233);
      final archivoOrigen = File('${tmp.path}/instalada.apk');
      await archivoOrigen.writeAsBytes(bytesOrigen);
      final delta = DeltaContador(archivoOrigen.path);
      delta.bytesReconstruidos = bytesApk;
      final oferta = ofertaConParche(bytesParche);
      final c = controlador(
        fuente: FuenteRemota(oferta, EstadoReleaseRemoto.activa),
        puente: PuenteContador(),
        delta: delta,
        cota: const Duration(milliseconds: 100),
        bytesParche: bytesParche,
      );
      final bajado = await c.descargarOReanudar();
      expect(bajado?.fase, FaseDescarga.parcheListo);
      // El servicio reporta «aplicando» con el % fijo:
      // la cota salta y, antes de descartar, cancela.
      delta.estadoReportado = 'aplicando';
      final e = await c
          .aplicarParche()
          .timeout(const Duration(seconds: 30));
      expect(delta.aplicaciones, 1);
      expect(delta.cancelaciones, greaterThanOrEqualTo(1),
          reason: 'descartar sin cancelar deja al servicio '
              'escribiendo el reconstruido borrado');
      expect(e?.fase, FaseDescarga.lista);
    });
  });

  group('A-06 · verificando persistido sin operación', () {
    test('refrescar lo recupera a pausada', () async {
      final oferta = ofertaSimple();
      final a = ActualizacionesRaiz.almacenEn(tmp, 'rel-10');
      await a.asegurar();
      await a.parcial.writeAsBytes(bytesApk);
      await a.guardarEstado(EstadoDescarga.deOferta(oferta)
          .copyWith(
              fase: FaseDescarga.verificando,
              downloadedBytes: bytesApk.length));
      final c = controlador(
        fuente: FuenteRemota(oferta, EstadoReleaseRemoto.activa),
        puente: PuenteContador(),
      );
      final e = await c.refrescar();
      expect(e?.fase, FaseDescarga.pausada,
          reason: 'verificando sin pasada viva es una '
              'pasada muerta: se recupera, no se clava');
    });
  });
}
