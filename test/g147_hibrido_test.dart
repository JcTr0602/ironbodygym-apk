// test/g147_hibrido_test.dart — 1.47 · G147-03 (lado
// Dart) y G147-04.
//
// · G147-03: las clases que el servicio nativo ya
//   clasifica de verdad (sinConexion, timeoutInactividad,
//   flujoVacio) son desenlace TERMINAL de la pasada en
//   el híbrido — no se delegan al motor Dart, que
//   repetiría la pasada entera contra el mismo muro.
//   Las clases de protocolo (http) sí siguen delegando.
// · G147-04: esperarParadaNativa sondea hasta que el
//   servicio deja de estar en curso; si la cota vence
//   sin parada, devuelve false (y el descarte no
//   borra nada — eso lo prueba el controlador en
//   g147_descarte_test.dart).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_descarga.dart';
import 'package:ironbody_gym/actualizador_descarga_hibrida.dart';
import 'package:ironbody_gym/actualizador_estado.dart';

class PuenteFalso implements PuenteDescargaNativa {
  PuenteFalso(this.guion);

  /// Las respuestas de estado(), en orden; la última
  /// se repite.
  final List<Map<dynamic, dynamic>?> guion;
  int _i = 0;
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
      : super(
            cliente: MockClient(
                (_) async => http.Response('', 500)));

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

OfertaActualizacion oferta() => OfertaActualizacion(
      releaseId: 'rel-9',
      version: '1.47.0',
      versionCode: 109,
      tamanoBytes: 4000,
      sha256: 'a' * 64,
      esObligatoria: false,
      urlDescarga: 'https://example.invalid/g.apk',
      urlExpiraEn: DateTime.now().toUtc().add(const Duration(hours: 1)),
      estadoRelease: EstadoReleaseRemoto.activa,
    );

EstadoDescarga estadoBase() => EstadoDescarga(
      releaseId: 'rel-9',
      versionCode: 109,
      sizeBytes: 4000,
      sha256: 'a' * 64,
      fase: FaseDescarga.descargando,
      downloadedBytes: 0,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<({ResultadoDescarga r, MotorEspia motor, AlmacenActualizacion almacen})>
      correr(List<Map<dynamic, dynamic>?> guion) async {
    final motor = MotorEspia();
    final puente = PuenteFalso(guion);
    final hibrido = DescargadorHibrido(
      motor: motor,
      puente: puente,
      intervaloSondeo: const Duration(milliseconds: 10),
      esAndroid: () => true,
    );
    final tmp = await Directory.systemTemp.createTemp('g147_hib_');
    final almacen = ActualizacionesRaiz.almacenEn(tmp, 'rel-9');
    await almacen.asegurar();
    await almacen.guardarEstado(estadoBase());
    final r = await hibrido.descargar(
      almacen: almacen,
      estado: estadoBase(),
      oferta: oferta(),
      renovarUrl: (_) async => null,
    );
    return (r: r, motor: motor, almacen: almacen);
  }

  test('G147-03 · sinConexion del nativo es terminal, no delega',
      () async {
    final s = await correr([
      {
        'resultado': 'en_curso',
        'bytes': 500,
        'total': 4000,
        'error': null,
        'motivoPausa': null,
      },
      {
        'resultado': 'error',
        'bytes': 500,
        'total': 4000,
        'error': 'sinConexion:UnknownHostException',
        'motivoPausa': null,
      },
    ]);
    expect(s.r.error, ClaseErrorDescarga.sinConexion);
    expect(s.r.detalle, 'sinConexion:UnknownHostException');
    expect(s.motor.pasadasDelegadas, 0,
        reason: 'la pasada no se repite contra el mismo muro');
    final fin = await s.almacen.leerEstado();
    expect(fin?.fase, FaseDescarga.error);
    expect(fin?.ultimoError, 'sinConexion:UnknownHostException');
    expect(fin?.intentos, 1);
  });

  test('G147-03 · timeoutInactividad y flujoVacio también terminales',
      () async {
    for (final (crudo, clase) in <(String, ClaseErrorDescarga)>[
      ('timeoutInactividad:nativo', ClaseErrorDescarga.timeoutInactividad),
      ('flujoVacio:nativo', ClaseErrorDescarga.flujoVacio),
    ]) {
      final s = await correr([
        {
          'resultado': 'error',
          'bytes': 0,
          'total': 4000,
          'error': crudo,
          'motivoPausa': null,
        },
      ]);
      expect(s.r.error, clase, reason: crudo);
      expect(s.motor.pasadasDelegadas, 0, reason: crudo);
    }
  });

  test('G147-03 · un error de protocolo (http) sigue delegando',
      () async {
    final s = await correr([
      {
        'resultado': 'error',
        'bytes': 0,
        'total': 4000,
        'error': 'http:500',
        'motivoPausa': null,
      },
    ]);
    expect(s.motor.pasadasDelegadas, 1);
    expect(s.r.error, ClaseErrorDescarga.http);
  });

  test('G147-04 · esperarParadaNativa: para y cota', () async {
    final puente = PuenteFalso([
      {'resultado': 'en_curso', 'bytes': 10},
      {'resultado': 'en_curso', 'bytes': 10},
      {'resultado': 'pausada', 'bytes': 10},
    ]);
    final hibrido = DescargadorHibrido(
      motor: MotorEspia(),
      puente: puente,
      intervaloSondeo: const Duration(milliseconds: 5),
      esAndroid: () => true,
    );
    expect(
        await hibrido.esperarParadaNativa(
            cota: const Duration(seconds: 2)),
        isTrue);

    final puenteVivo = PuenteFalso([
      {'resultado': 'en_curso', 'bytes': 10},
    ]);
    final hibrido2 = DescargadorHibrido(
      motor: MotorEspia(),
      puente: puenteVivo,
      intervaloSondeo: const Duration(milliseconds: 5),
      esAndroid: () => true,
    );
    expect(
        await hibrido2.esperarParadaNativa(
            cota: const Duration(milliseconds: 60)),
        isFalse,
        reason: 'sin parada dentro de la cota no se finge');

    // Canal mudo: no hay servicio que esperar.
    final hibrido3 = DescargadorHibrido(
      motor: MotorEspia(),
      puente: PuenteFalso([null]),
      intervaloSondeo: const Duration(milliseconds: 5),
      esAndroid: () => true,
    );
    expect(await hibrido3.esperarParadaNativa(), isTrue);
  });
}
