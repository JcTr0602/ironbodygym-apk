// test/porte_actualizador_145_test.dart (Gestion)
// 1.45 · Porte del actualizador (Paso 1 + §B + FLU-4):
// el estimador de presentación, el motivo de pausa
// persistido (M1.3) y las novedades en el estado (§D).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_descarga.dart';
import 'package:ironbody_gym/actualizador_estado.dart';
import 'package:ironbody_gym/estimador_descarga.dart';

OfertaActualizacion _oferta() => const OfertaActualizacion(
      releaseId: 'rel-145',
      versionCode: 107,
      tamanoBytes: 1000000,
      sha256:
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      version: '1.45.0',
      notes: '### Gestión\n- Bandeja de avisos nueva',
    );

void main() {
  group('EstimadorDescarga (FLU-4)', () {
    test('sin base no da cifra; con lapso de 2 s sí', () {
      final e = EstimadorDescarga(
          lapsoMinimo: const Duration(seconds: 2));
      final t0 = DateTime(2026, 12, 5, 10);
      e.registrar(t0, 0);
      e.registrar(t0.add(const Duration(seconds: 1)), 500000);
      expect(e.bytesPorSegundo(), isNull,
          reason: 'lapso de 1 s < 2 s: aún no se dice cifra');
      e.registrar(t0.add(const Duration(seconds: 3)), 1500000);
      final v = e.bytesPorSegundo();
      expect(v, isNotNull);
      expect(v!, closeTo(500000, 1));
      final eta = e.etaPara(1000000);
      expect(eta, const Duration(seconds: 2));
    });

    test('velocidad cero cuando los bytes no avanzan', () {
      final e = EstimadorDescarga(
          lapsoMinimo: const Duration(seconds: 2));
      final t0 = DateTime(2026, 12, 5, 10);
      e.registrar(t0, 1000);
      e.registrar(t0.add(const Duration(seconds: 5)), 1000);
      expect(e.bytesPorSegundo(), 0,
          reason: 'la pantalla lo dice en llano, no calla');
    });

    test('una muestra menor reinicia la ventana', () {
      final e = EstimadorDescarga(
          lapsoMinimo: const Duration(seconds: 2));
      final t0 = DateTime(2026, 12, 5, 10);
      e.registrar(t0, 900000);
      e.registrar(t0.add(const Duration(seconds: 3)), 100);
      expect(e.bytesPorSegundo(), isNull,
          reason: 'mezclar dos descargas daría una velocidad falsa');
    });

    test('textoQuedan en palabras de la casa', () {
      expect(textoQuedan(const Duration(seconds: 30)),
          'Quedan unos 30 s');
      expect(textoQuedan(const Duration(seconds: 55)), 'Queda ~1 min');
      expect(textoQuedan(const Duration(minutes: 4)),
          'Quedan unos 4 min');
    });
  });

  group('Estado: motivoPausa (M1.3) y §D', () {
    test('desdeOferta siembra notas y versión; el motivo viaja', () {
      final e = EstadoDescarga.deOferta(_oferta());
      expect(e.notas, contains('Bandeja de avisos'));
      expect(e.versionNombre, '1.45.0');
      final pausado = e.copyWith(
        fase: FaseDescarga.pausada,
        motivoPausa: MotivoPausaDescarga.corte.name,
      );
      final vuelta = EstadoDescarga.fromJson(pausado.toJson());
      expect(vuelta, isNotNull);
      expect(vuelta!.motivoPausa, 'corte');
      expect(vuelta.notas, e.notas);
      expect(vuelta.versionNombre, '1.45.0');
    });

    test('limpiarMotivoPausa lo borra sin tocar el resto', () {
      final e = EstadoDescarga.deOferta(_oferta()).copyWith(
        motivoPausa: MotivoPausaDescarga.wifi.name,
      );
      final limpio = e.copyWith(limpiarMotivoPausa: true);
      expect(limpio.motivoPausa, isNull);
      expect(limpio.releaseId, e.releaseId);
    });

    test('un estado viejo sin motivo_pausa parsea a null', () {
      final viejo =
          Map<String, dynamic>.from(EstadoDescarga.deOferta(_oferta()).toJson())
            ..remove('motivo_pausa')
            ..remove('notas')
            ..remove('version_nombre');
      final e = EstadoDescarga.fromJson(viejo);
      expect(e, isNotNull);
      expect(e!.motivoPausa, isNull);
      expect(e.notas, isNull);
    });
  });
}
