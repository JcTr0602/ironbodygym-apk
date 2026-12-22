// test/g154_descargador_sello_test.dart — Gestión 1.54
// Cura del descargador (paridad con el diagnóstico de
// la cazada de campo de GymCuba 0.7.3, 2026-12-22:
// caza_descargador_073/DIAGNOSTICO.md). El defecto vive
// también en Gestión: la sesión nativa es un objeto
// global sin sello, `iniciar` es «dispara y olvida» y
// los descartes de refrescar() no consultaban la sonda.
//
// Cadena A (sello de sesión, híbrida): una pasada cuya
// primera lectura es el `completa` RANCIO de una
// sesión anterior NO desenlaza ni quema el parcial:
// los desenlaces que fabrican el estado del tramo
// (completa/pausada/cancelada) se ignoran hasta ver
// el primer `en_curso` de SU sesión (`error` y lo
// desconocido conservan la semántica adjudicada en
// G147-03/HB-07). Y si el servicio nunca estampa
// `en_curso`, la pasada falla con error visible
// (`nativa_sin_sello`), jamás `completa`.
//
// Cadena B (descartes con sesión retirada,
// controlador): con una sesión pausada reanudable,
// refrescar() cancela la sesión ANTES de descartar la
// carpeta que no coincide; con la sesión viva que no
// para, NO borra nada. Y la sonda previa a
// reconciliar: `descargando` con el servicio en curso
// no se degrada a pausada, y una `pausada` con el
// servicio en curso se pinta como la descarga viva
// que es.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_controlador.dart';
import 'package:ironbody_gym/actualizador_descarga.dart';
import 'package:ironbody_gym/actualizador_descarga_hibrida.dart';
import 'package:ironbody_gym/actualizador_estado.dart';
import 'package:ironbody_gym/actualizador_fuente.dart';
import 'package:ironbody_gym/actualizador_nativo.dart';
import 'package:ironbody_gym/actualizador_telemetria.dart';
import 'package:ironbody_gym/actualizador_verificacion.dart';

// ── Arnés de la híbrida (el patrón de g151) ─────────

class PuenteFalso implements PuenteDescargaNativa {
  PuenteFalso(this.guion);

  final List<Map<dynamic, dynamic>?> guion;
  int _i = 0;
  int lecturas = 0;
  int llamadasCancelar = 0;

  @override
  Future<bool> iniciar({
    required String url,
    required String rutaParcial,
    required String rutaEstado,
    required int tamanoBytes,
    String? etag,
    required bool esParche,
    String? versionNombre,
  }) async =>
      true;

  @override
  Future<Map<dynamic, dynamic>?> estado() async {
    lecturas++;
    final r = guion[_i < guion.length ? _i : guion.length - 1];
    _i++;
    return r;
  }

  @override
  Future<void> pausar() async {}

  @override
  Future<void> cancelar() async {
    llamadasCancelar++;
  }
}

class MotorEspia extends DescargadorActualizacion {
  MotorEspia()
      : super(cliente: MockClient((_) async => http.Response('', 500)));

  int pasadasDelegadas = 0;

  @override
  Future<ResultadoDescarga> descargar({
    required AlmacenActualizacion almacen,
    required EstadoDescarga estado,
    required OfertaActualizacion oferta,
    required Future<OfertaActualizacion?> Function(OfertaActualizacion)
        renovarUrl,
    void Function(EstadoDescarga)? alProgreso,
  }) async {
    pasadasDelegadas++;
    return const ResultadoDescarga(
        descargados: 0, error: ClaseErrorDescarga.http);
  }
}

Map<dynamic, dynamic> lectura(String resultado, int bytes) => {
      'resultado': resultado,
      'bytes': bytes,
      'total': 4000,
      'error': null,
      'motivoPausa': null,
    };

// ── Arnés del controlador (el patrón de g147) ───────

class PuenteDobleControlador implements PuenteActualizador {
  @override
  Future<InfoApk?> infoInstalada() async => const InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: 108,
      certificadoSha256: 'cert-bueno');

  @override
  Future<InfoApk?> infoApk(String ruta) async => const InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: 110,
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

  OfertaActualizacion ofertaHibrida() => OfertaActualizacion(
        releaseId: 'rel-9',
        version: '1.54.0',
        versionCode: 110,
        tamanoBytes: 4000,
        sha256: 'a' * 64,
        esObligatoria: false,
        urlDescarga: 'https://example.invalid/g.apk',
        urlExpiraEn: DateTime.now().toUtc().add(const Duration(hours: 1)),
        estadoRelease: EstadoReleaseRemoto.activa,
      );

  EstadoDescarga estadoHibrida() => EstadoDescarga(
        releaseId: 'rel-9',
        versionCode: 110,
        sizeBytes: 4000,
        sha256: 'a' * 64,
        fase: FaseDescarga.descargando,
        downloadedBytes: 0,
      );

  Future<({ResultadoDescarga r, MotorEspia motor, PuenteFalso puente})>
      correrHibrida(
    List<Map<dynamic, dynamic>?> guion, {
    Duration ventanaSello = const Duration(seconds: 10),
  }) async {
    final motor = MotorEspia();
    final puente = PuenteFalso(guion);
    final hibrido = DescargadorHibrido(
      motor: motor,
      puente: puente,
      intervaloSondeo: const Duration(milliseconds: 50),
      corteSinProgreso: const Duration(seconds: 5),
      ventanaSello: ventanaSello,
      esAndroid: () => true,
    );
    final tmp = await Directory.systemTemp.createTemp('g154_hib_');
    final almacen = ActualizacionesRaiz.almacenEn(tmp, 'rel-9');
    await almacen.asegurar();
    await almacen.guardarEstado(estadoHibrida());
    final r = await hibrido.descargar(
      almacen: almacen,
      estado: estadoHibrida(),
      oferta: ofertaHibrida(),
      renovarUrl: (_) async => null,
    );
    return (r: r, motor: motor, puente: puente);
  }

  group('Cadena A · sello de sesión', () {
    test(
        'el completa RANCIO de una sesión anterior no '
        'desenlaza la pasada: manda el desenlace de SU '
        'sesión', () async {
      final s = await correrHibrida([
        // La sesión anterior del proceso terminó entera:
        // su `completa` sigue en el objeto global cuando
        // esta pasada arranca y el servicio aún no ha
        // estampado la sesión nueva.
        lectura('completa', 4000),
        lectura('en_curso', 100),
        lectura('en_curso', 2000),
        lectura('completa', 4000),
      ]);
      expect(s.r.completa, isTrue);
      expect(s.motor.pasadasDelegadas, 0);
      expect(s.puente.lecturas, 4,
          reason: 'la pasada consumió las lecturas de SU '
              'sesión; con el defecto desenlazaba en la '
              'primera (la rancia)');
    });

    test(
        'sin en_curso jamás: error visible '
        'nativa_sin_sello, nunca completa ni delegación',
        () async {
      final s = await correrHibrida(
        [lectura('pausada', 1500)],
        ventanaSello: const Duration(milliseconds: 300),
      );
      expect(s.r.completa, isFalse);
      expect(s.r.error, ClaseErrorDescarga.timeoutInactividad);
      expect(s.r.detalle, 'nativa_sin_sello');
      expect(s.motor.pasadasDelegadas, 0,
          reason: 'el desenlace falso no se produce ni '
              'se delega: la pasada falla a la vista');
      expect(s.puente.llamadasCancelar, greaterThanOrEqualTo(1));
    });

    test(
        'el error sin sello queda persistido como error '
        'con su intento (la pantalla lo enseña)', () async {
      final motor = MotorEspia();
      final puente = PuenteFalso([lectura('completa', 4000)]);
      final hibrido = DescargadorHibrido(
        motor: motor,
        puente: puente,
        intervaloSondeo: const Duration(milliseconds: 50),
        corteSinProgreso: const Duration(seconds: 5),
        ventanaSello: const Duration(milliseconds: 300),
        esAndroid: () => true,
      );
      final tmp = await Directory.systemTemp.createTemp('g154_hib2_');
      final almacen = ActualizacionesRaiz.almacenEn(tmp, 'rel-9');
      await almacen.asegurar();
      await almacen.guardarEstado(estadoHibrida());
      final r = await hibrido.descargar(
        almacen: almacen,
        estado: estadoHibrida(),
        oferta: ofertaHibrida(),
        renovarUrl: (_) async => null,
      );
      expect(r.detalle, 'nativa_sin_sello');
      final persistido = await almacen.leerEstado();
      expect(persistido?.fase, FaseDescarga.error);
      expect(persistido?.ultimoError,
          'timeoutInactividad:nativa_sin_sello');
      expect(persistido?.intentos, 1);
    });

    test(
        'el primer en_curso sella al instante: el '
        'camino sano no cambia', () async {
      final s = await correrHibrida([
        lectura('en_curso', 100),
        lectura('completa', 4000),
      ]);
      expect(s.r.completa, isTrue);
      expect(s.puente.lecturas, 2);
      expect(s.motor.pasadasDelegadas, 0);
    });
  });

  group('Cadena B · refrescar con sesión nativa', () {
    const canal = MethodChannel('ironbody_gym/actualizador');

    late Directory tmp;
    late String resultadoServicio;
    late bool cancelarRetiraSesion;
    var cancelacionesPedidas = 0;

    final oferta = OfertaActualizacion(
      releaseId: 'rel-110',
      version: '1.54.0',
      versionCode: 110,
      tamanoBytes: 4000,
      sha256: 'a' * 64,
      esObligatoria: false,
      urlDescarga: 'https://example.invalid/gestion.apk',
      urlExpiraEn: DateTime.now().toUtc().add(const Duration(hours: 1)),
      estadoRelease: EstadoReleaseRemoto.activa,
    );

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('g154_ref_');
      resultadoServicio = 'pausada';
      cancelarRetiraSesion = true;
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
            // El nativo curado: cancelar una sesión
            // pausada la cierra (`cancelada`); una en
            // curso se detiene y aterriza en `pausada`,
            // y la siguiente cancelación la retira.
            if (cancelarRetiraSesion) {
              resultadoServicio = resultadoServicio == 'en_curso'
                  ? 'pausada'
                  : 'cancelada';
            }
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

    ActualizadorControlador controlador() => ActualizadorControlador(
          fuente: FuenteActualizacionSimple(oferta),
          puente: PuenteDobleControlador(),
          telemetria: TelemetriaActualizacion(
              directorioRaiz: tmp, hashInstalacion: 'hash'),
          raiz: () async => tmp,
          crearDescargador: () => DescargadorActualizacion(
            cliente: MockClient((_) async => http.Response('', 500)),
          ),
        );

    Future<AlmacenActualizacion> sembrar(
      EstadoDescarga estado, {
      int bytesParcial = 100,
    }) async {
      final almacen =
          ActualizacionesRaiz.almacenEn(tmp, oferta.releaseId);
      await almacen.asegurar();
      if (bytesParcial > 0) {
        await almacen.parcial
            .writeAsBytes(List<int>.filled(bytesParcial, 3));
      }
      await almacen.guardarEstado(estado);
      return almacen;
    }

    test(
        'pausada reanudable + oferta que no coincide: '
        'la sesión se cancela ANTES de descartar y la '
        'carpeta se descarta', () async {
      final almacen = await sembrar(EstadoDescarga(
        releaseId: 'rel-110',
        versionCode: 110,
        sizeBytes: 4000,
        sha256: 'b' * 64, // no coincide con la oferta
        fase: FaseDescarga.pausada,
        downloadedBytes: 100,
      ));
      final devuelto = await controlador().refrescar();
      expect(cancelacionesPedidas, greaterThanOrEqualTo(1),
          reason: 'el descarte consultó la sonda y pidió '
              'la cancelación de la sesión reanudable');
      expect(await almacen.directorio.exists(), isFalse,
          reason: 'retirada la sesión, el descarte sí '
              'borra la carpeta');
      expect(devuelto?.fase, FaseDescarga.ofrecida);
      expect(devuelto?.releaseId, oferta.releaseId);
    });

    test(
        'sesión viva que nunca para: refrescar NO '
        'borra la carpeta y devuelve el estado '
        'persistido tal cual', () async {
      resultadoServicio = 'en_curso';
      cancelarRetiraSesion = false;
      final almacen = await sembrar(EstadoDescarga(
        releaseId: 'rel-110',
        versionCode: 110,
        sizeBytes: 4000,
        sha256: 'b' * 64,
        fase: FaseDescarga.pausada,
        downloadedBytes: 100,
      ));
      final devuelto = await controlador().refrescar();
      expect(cancelacionesPedidas, greaterThanOrEqualTo(1));
      expect(await almacen.directorio.exists(), isTrue,
          reason: 'bajo una sesión viva no se borra '
              'nada (fail-closed, la regla de G147-04)');
      expect(devuelto?.sha256, 'b' * 64,
          reason: 'el estado persistido se devuelve sin '
              'tocar: el descarte queda para el '
              'siguiente refresco');
    });

    test(
        'descargando con el servicio en curso NO se '
        'degrada a pausada (la sesión huérfana sigue '
        'viva)', () async {
      resultadoServicio = 'en_curso';
      await sembrar(EstadoDescarga.deOferta(oferta).copyWith(
        fase: FaseDescarga.descargando,
        downloadedBytes: 100,
      ));
      final devuelto = await controlador().refrescar();
      expect(devuelto?.fase, FaseDescarga.descargando,
          reason: 'la sonda manda: degradarla pintaría '
              'una pausa falsa sobre una descarga que '
              'se mueve');
    });

    test(
        'descargando sin servicio vivo se degrada a '
        'pausada como siempre (pasada muerta)',
        () async {
      resultadoServicio = 'inactiva';
      await sembrar(EstadoDescarga.deOferta(oferta).copyWith(
        fase: FaseDescarga.descargando,
        downloadedBytes: 100,
      ));
      final devuelto = await controlador().refrescar();
      expect(devuelto?.fase, FaseDescarga.pausada);
    });

    test(
        'pausada con el servicio en curso (reanudada '
        'desde la notificación) se pinta descargando',
        () async {
      resultadoServicio = 'en_curso';
      final almacen = await sembrar(EstadoDescarga.deOferta(oferta)
          .copyWith(
        fase: FaseDescarga.pausada,
        downloadedBytes: 100,
      ));
      final devuelto = await controlador().refrescar();
      expect(devuelto?.fase, FaseDescarga.descargando,
          reason: 'la fase viva es la del servicio, no '
              'la foto vieja de disco');
      final persistido = await almacen.leerEstado();
      expect(persistido?.fase, FaseDescarga.descargando);
    });
  });
}
