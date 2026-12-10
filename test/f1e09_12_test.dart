import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/comunidad_panel.dart';
import 'package:ironbody_gym/estadisticas_servicios.dart';
import 'package:ironbody_gym/guia_validacion.dart';
import 'package:ironbody_gym/gympedia_almacen.dart';
import 'package:ironbody_gym/gympedia_validacion.dart';

void main() {
  group('F1E-09 comunidad triestado', () {
    test('ok:true sin lista → null; con lista vacía → vacío', () {
      expect(parsePerfilesComunidad(const {'ok': true}), isNull);
      expect(
          parsePerfilesComunidad(const {'ok': true, 'perfiles': []}),
          isEmpty);
      expect(
          reportesNuevosDesdeRespuesta(
              const {'ok': true, 'reportes_pendientes_ids': 'x'}, 0),
          isNull);
      expect(
          reportesNuevosDesdeRespuesta(
              const {
                'ok': true,
                'reportes_pendientes_ids': [1, 5]
              },
              3),
          1);
    });
  });

  group('F1E-10/11 estadísticas', () {
    test('botePorVentana por instante: rotación a mediodía', () {
      final botes = [
        {
          'id': 1,
          'abierto_en': '2026-12-01T08:00:00',
          'cerrado_en': '2026-12-05T12:00:00',
        },
        {
          'id': 2,
          'abierto_en': '2026-12-05T12:00:00',
          'cerrado_en': null,
        },
      ];
      // Venta de la mañana del día de rotación: bote 1.
      expect(botePorVentana(botes, '2026-12-05T09:00:00'), 1);
      // Venta de la tarde: bote 2.
      expect(botePorVentana(botes, '2026-12-05T15:00:00'), 2);
    });

    test('diasDesdePrimeraVenta no pierde el día del salto '
        'de primavera', () {
      // America/Havana salta el 2026-03-08: entre el 7 y el
      // 9 hay 47 h locales pero 2 días calendario → 3 días
      // contando ambos extremos.
      final ventas = [
        {'fecha': '2026-03-07'},
      ];
      expect(
          diasDesdePrimeraVenta(ventas, DateTime(2026, 3, 9)), 3);
    });

    test('csvEstadisticas neutraliza la fórmula con espacios '
        'delante', () {
      final csv = csvEstadisticas(['nombre'], [
        [' =2+5'],
        ['\t@SUM(A1:A2)'],
        ['texto normal'],
      ]);
      expect(csv, contains("' =2+5"));
      expect(csv, contains("'\t@SUM(A1:A2)"));
      expect(csv, contains('texto normal'));
    });
  });

  group('F1E-12 contenido', () {
    test('el almacén rechaza un slug inválido sin red', () async {
      const almacen = AlmacenImagenesGympediaHttp();
      expect(await almacen.subir('Slug Malo!', [1, 2]), -1);
      expect(await almacen.borrar('../fuera'), isFalse);
    });

    test('pasos/errores con elemento en blanco se rechazan', () {
      final errores = GympediaValidacion.validar({
        'id': 'press-banca',
        'titulo': 'Press banca',
        'categoria': 'fuerza',
        'nivel': 'esencial',
        'lo_esencial': 'x',
        'explicacion_md': 'x',
        'pasos': ['Aprieta el core', '   '],
        'referencias': [
          {'titulo': 'a', 'fuente': 'b', 'url': 'https://x.com'},
          {'titulo': 'a', 'fuente': 'b', 'url': 'https://y.com'},
        ],
        'sello': 'evidencia',
      }, slugsPublicados: const {});
      expect(errores.join(' '), contains('vacío'));
    });

    test('referencia con URL sin host se rechaza', () {
      final errores = GympediaValidacion.validar({
        'id': 'press-banca',
        'titulo': 'Press banca',
        'categoria': 'fuerza',
        'nivel': 'esencial',
        'lo_esencial': 'x',
        'explicacion_md': 'x',
        'referencias': [
          {'titulo': 'a', 'fuente': 'b', 'url': 'https://'},
          {'titulo': 'a', 'fuente': 'b', 'url': 'https://y.com'},
        ],
        'sello': 'evidencia',
      }, slugsPublicados: const {});
      expect(errores.join(' '), contains('URL completas'));
    });

    test('sinónimos de la Guía se deduplican normalizados', () {
      final errores = GuiaValidacion.validar({
        'id': 'press-banca',
        'titulo': 'Press banca',
        'sinonimos': ['press banca'],
        'equipoId': 'banca',
      }, equiposVigentes: const {'banca'});
      expect(errores.join(' '), contains('propio título'));
      final errores2 = GuiaValidacion.validar({
        'id': 'press-banca',
        'titulo': 'Press banca',
        'sinonimos': ['Empuje', 'EMPUJE'],
        'equipoId': 'banca',
      }, equiposVigentes: const {'banca'});
      expect(errores2.join(' '), contains('repetido'));
    });
  });
}
