// test/g151_act_hibrida_test.dart (Gestión 1.51)
// PORTE ACT: pieza 10 (HB-06/HB-07) + etapa 2 cura 2 de
// GymCuba 0.6.3, adaptadas a la híbrida de Gestión.
// · HB-06: cualquier cambio de bytes (también una
//   REGRESIÓN del servicio al reiniciar su rango)
//   renovaba el reloj sin progreso: el bucle de
//   reinicios no moría nunca. Ahora manda el máximo
//   visto, con UN crédito de reinicio sano.
// · HB-07: cualquier resultado distinto de `en_curso`
//   confirmaba la parada en esperarParadaNativa y el
//   default del bucle delegaba al instante ante un
//   resultado desconocido, sobre archivos que el
//   servicio podía seguir escribiendo.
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

OfertaActualizacion oferta() => OfertaActualizacion(
      releaseId: 'rel-9',
      version: '1.51.0',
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

Map<dynamic, dynamic> enCurso(int bytes) => {
      'resultado': 'en_curso',
      'bytes': bytes,
      'total': 4000,
      'error': null,
      'motivoPausa': null,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<({ResultadoDescarga r, MotorEspia motor, PuenteFalso puente})>
      correr(
    List<Map<dynamic, dynamic>?> guion, {
    Duration corte = const Duration(milliseconds: 300),
    Duration intervalo = const Duration(milliseconds: 100),
  }) async {
    final motor = MotorEspia();
    final puente = PuenteFalso(guion);
    final hibrido = DescargadorHibrido(
      motor: motor,
      puente: puente,
      intervaloSondeo: intervalo,
      corteSinProgreso: corte,
      esAndroid: () => true,
    );
    final tmp = await Directory.systemTemp.createTemp('g151_hib_');
    final almacen = ActualizacionesRaiz.almacenEn(tmp, 'rel-9');
    await almacen.asegurar();
    await almacen.guardarEstado(estadoBase());
    final r = await hibrido.descargar(
      almacen: almacen,
      estado: estadoBase(),
      oferta: oferta(),
      renovarUrl: (_) async => null,
    );
    return (r: r, motor: motor, puente: puente);
  }

  test('HB-07: esperarParadaNativa no confirma la parada '
      'ante un resultado desconocido', () async {
    final puente = PuenteFalso([
      {'resultado': 'raro_desconocido', 'bytes': 10},
      {'resultado': 'raro_desconocido', 'bytes': 10},
      {'resultado': 'pausada', 'bytes': 10},
    ]);
    final hibrido = DescargadorHibrido(
      motor: MotorEspia(),
      puente: puente,
      intervaloSondeo: const Duration(milliseconds: 10),
      esAndroid: () => true,
    );
    final paro = await hibrido.esperarParadaNativa(
        cota: const Duration(seconds: 5));
    expect(paro, isTrue,
        reason: 'para cuando el servicio dice pausada, no antes');
  });

  test('HB-07: esperarParadaNativa con desconocido eterno '
      'agota la cota y devuelve false', () async {
    final puente = PuenteFalso([
      {'resultado': 'raro_desconocido', 'bytes': 10},
    ]);
    final hibrido = DescargadorHibrido(
      motor: MotorEspia(),
      puente: puente,
      intervaloSondeo: const Duration(milliseconds: 10),
      esAndroid: () => true,
    );
    final paro = await hibrido.esperarParadaNativa(
        cota: const Duration(milliseconds: 200));
    expect(paro, isFalse);
  });

  test('HB-07: un resultado desconocido en el bucle no '
      'delega al instante: sondea, cancela y espera la '
      'parada real', () async {
    final s = await correr([
      {'resultado': 'raro_desconocido', 'bytes': 100},
      {'resultado': 'raro_desconocido', 'bytes': 100},
      {'resultado': 'raro_desconocido', 'bytes': 100},
      {'resultado': 'raro_desconocido', 'bytes': 100},
      {'resultado': 'raro_desconocido', 'bytes': 100},
      {'resultado': 'raro_desconocido', 'bytes': 100},
      {'resultado': 'pausada', 'bytes': 100},
    ]);
    expect(s.puente.llamadasCancelar, greaterThanOrEqualTo(1),
        reason: 'ante lo desconocido se pide la parada, no '
            'se delega sobre un servicio vivo');
    expect(s.motor.pasadasDelegadas, 1,
        reason: 'tras la parada confirmada, delega');
  });

  test('HB-06 + cura 2: el reinicio de rango sano completa '
      'con su crédito, sin delegar', () async {
    final s = await correr([
      enCurso(3000),
      enCurso(0), // reinicio de rango: crédito abierto
      enCurso(1000),
      enCurso(2000),
      enCurso(3000),
      {
        'resultado': 'completa',
        'bytes': 4000,
        'total': 4000,
        'error': null,
        'motivoPausa': null,
      },
    ]);
    expect(s.r.completa, isTrue);
    expect(s.motor.pasadasDelegadas, 0);
  });

  test('HB-06: agotado el crédito, el bucle de reinicios '
      'muere por sin progreso y delega', () async {
    final reloj = Stopwatch()..start();
    final s = await correr([
      enCurso(3000),
      enCurso(0), // 1ª regresión: crédito
      enCurso(1000),
      enCurso(2000),
      enCurso(0), // 2ª regresión: crédito agotado
      enCurso(1000),
      enCurso(2000),
      enCurso(3000), // iguala el máximo: no supera, no renueva
      enCurso(3000),
      {'resultado': 'pausada', 'bytes': 3000},
    ]);
    reloj.stop();
    expect(s.motor.pasadasDelegadas, 1,
        reason: 'el corte sin progreso delega al motor');
    expect(s.puente.llamadasCancelar, greaterThanOrEqualTo(1));
    // Con la regla vieja (cualquier cambio renueva), el
    // corte llegaría ~un corte entero DESPUÉS del último
    // cambio (≈1,2 s con este guion); con el máximo, el
    // último avance acreditado es el de los 2000 del
    // crédito y el corte cae mucho antes.
    expect(reloj.elapsedMilliseconds, lessThan(1050),
        reason: 'el corte manda desde el máximo, no desde '
            'el último cambio');
  });
}
