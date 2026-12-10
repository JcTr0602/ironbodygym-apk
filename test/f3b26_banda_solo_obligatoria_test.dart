// F3B-26 (Gestión 1.48, E-F3B-SIS): la banda de
// actualización solo aparece si la actualización es
// obligatoria; la opcional vive solo en la fila de
// Ajustes, con el mismo veredicto y su fecha.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/ui/banda_actualizacion.dart';
import 'package:ironbody_gym/version_aviso.dart';

VeredictoVersionGestion _veredicto(String estado) => VeredictoVersionGestion(
      estado: estado,
      instalada: '1.47.0',
      ultima: '1.48.0',
      minima: '1.40.0',
    );

OfertaActualizacion _oferta({bool obligatoria = false}) =>
    OfertaActualizacion(
      releaseId: 'rel-1',
      version: '1.48.0',
      versionCode: 110,
      tamanoBytes: 1000,
      sha256: 'a' * 64,
      esObligatoria: obligatoria,
    );

void main() {
  group('F3B-26 · obligatoriedad', () {
    test('veredicto mínima = obligatoria', () {
      expect(
          actualizacionEsObligatoria(veredicto: _veredicto('minima')),
          isTrue);
    });
    test('veredicto recomendada = opcional', () {
      expect(
          actualizacionEsObligatoria(veredicto: _veredicto('recomendada')),
          isFalse);
    });
    test('oferta obligatoria basta aunque el veredicto sea recomendada', () {
      expect(
          actualizacionEsObligatoria(
              veredicto: _veredicto('recomendada'),
              oferta: _oferta(obligatoria: true)),
          isTrue);
    });
    test('sin fuentes no hay obligatoriedad', () {
      expect(actualizacionEsObligatoria(), isFalse);
    });
  });

  group('F3B-26 · presencia de la banda', () {
    test('obligatoria con aviso: banda visible', () {
      expect(
          bandaActualizacionVisible(
              requiereAviso: true, veredicto: _veredicto('minima')),
          isTrue);
    });
    test('opcional con aviso: SIN banda (espera en Ajustes)', () {
      expect(
          bandaActualizacionVisible(
              requiereAviso: true, veredicto: _veredicto('recomendada')),
          isFalse);
    });
    test('oferta opcional: SIN banda', () {
      expect(
          bandaActualizacionVisible(
              requiereAviso: true,
              veredicto: _veredicto('recomendada'),
              oferta: _oferta()),
          isFalse);
    });
    test('al día (sin aviso): nunca banda, ni siendo mínima el dato', () {
      expect(
          bandaActualizacionVisible(
              requiereAviso: false, veredicto: _veredicto('minima')),
          isFalse);
    });
  });

  group('F3B-26 · fila de Ajustes con su fecha', () {
    test('comprobada con fecha: el subtítulo la lleva', () {
      final t = textoEstadoFilaActualizacion(
        oferta: null,
        estado: null,
        comprobada: true,
        comprobadaEn: DateTime(2026, 12, 10, 9, 30),
      );
      expect(t, startsWith('Al día'));
      expect(t, contains('Comprobado el'));
      expect(t, contains('10/12/2026'));
    });
    test('sin fecha no se inventa ninguna', () {
      final t = textoEstadoFilaActualizacion(
        oferta: null,
        estado: null,
        comprobada: true,
      );
      expect(t, 'Al día');
    });
    test('sin comprobar: ni «al día» ni fecha', () {
      final t = textoEstadoFilaActualizacion(
        oferta: null,
        estado: null,
        comprobada: false,
        comprobadaEn: DateTime(2026, 12, 10),
      );
      expect(t, 'Sin comprobar todavía');
    });
    test('disponible opcional: veredicto y fecha juntos', () {
      final t = textoEstadoFilaActualizacion(
        oferta: _oferta(),
        estado: null,
        comprobada: true,
        comprobadaEn: DateTime(2026, 12, 10),
      );
      expect(t, contains('Disponible: la 1.48.0'));
      expect(t, contains('Comprobado el'));
    });
  });
}
