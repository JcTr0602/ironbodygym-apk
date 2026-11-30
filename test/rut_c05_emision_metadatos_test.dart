import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/ui/editor_rutinas_gym.dart';

/// RUT C-05 · mitad app de Gestión (emisión): el editor de
/// rutinas conserva y re-emite los metadatos de programa
/// que la rutina ya trae (programa_id, dia_orden, nivel,
/// objetivo, dias_semana), saneados con las MISMAS reglas
/// del servidor (admin_guardar_rutina, ADJ-RUT-C-05):
/// textos con btrim y tope 64/40/120, dia_orden 1–31,
/// dias_semana 1–7; lo ausente o inválido NO viaja (sin
/// clamp). Sin metadatos, el guardado es idéntico al de
/// siempre (cero cambio de comportamiento).
void main() {
  const ejercicios = [
    EjercicioGymAdmin(
      fichaId: 'f1',
      series: [SerieGymAdmin(repsMin: 10)],
    ),
  ];

  group('RUT C-05 · lectura tolerante (fromJson)', () {
    test('lee los 5 metadatos de la FILA, con prioridad '
        'sobre el contenido', () {
      final r = RutinaGymAdmin.fromJson({
        'id': 8,
        'nombre': 'Torso A',
        'ficha_ids': ['f1'],
        'programa_id': 'torso-pierna',
        'dia_orden': 1,
        'nivel': 'Intermedio',
        'objetivo': 'Hipertrofia',
        'dias_semana': 4,
        'contenido': {
          'nota': '',
          'ejercicios': [
            {
              'ficha_id': 'f1',
              'series': [
                {'tipo': 'normal', 'reps_min': 10, 'reps_max': 10},
              ],
            },
          ],
          'programa_id': 'otro-programa',
          'nivel': 'Principiante',
        },
      });
      expect(r.programaId, 'torso-pierna');
      expect(r.diaOrden, 1);
      expect(r.nivel, 'Intermedio');
      expect(r.objetivo, 'Hipertrofia');
      expect(r.diasSemana, 4);
    });

    test('sin metadatos en la fila, caen los del contenido; '
        'los enteros como texto se toleran', () {
      final r = RutinaGymAdmin.fromJson({
        'id': 9,
        'nombre': 'Pierna B',
        'ficha_ids': ['f1'],
        'contenido': {
          'ejercicios': [
            {
              'ficha_id': 'f1',
              'series': [
                {'tipo': 'normal', 'reps_min': 10, 'reps_max': 10},
              ],
            },
          ],
          'programa_id': ' torso-pierna ',
          'dia_orden': '2',
          'dias_semana': 4.0,
        },
      });
      expect(r.programaId, 'torso-pierna');
      expect(r.diaOrden, 2);
      expect(r.diasSemana, 4);
      expect(r.nivel, isNull);
      expect(r.objetivo, isNull);
    });

    test('una rutina sin programa no trae ningún metadato', () {
      final r = RutinaGymAdmin.fromJson({
        'id': 1,
        'nombre': 'Vieja',
        'ficha_ids': ['a'],
      });
      expect(r.programaId, isNull);
      expect(r.diaOrden, isNull);
      expect(r.nivel, isNull);
      expect(r.objetivo, isNull);
      expect(r.diasSemana, isNull);
      expect(r.metadatosPrograma, isEmpty);
    });
  });

  group('RUT C-05 · saneo con las reglas del servidor', () {
    test('textos: btrim y topes 64/40/120; vacío no viaja', () {
      final m = metadatosProgramaSaneados(
        programaId: '  ${'p' * 70}  ',
        nivel: 'n' * 41,
        objetivo: 'o' * 121,
        diaOrden: 3,
        diasSemana: 4,
      );
      expect(m['programa_id'], 'p' * 64);
      expect(m['nivel'], 'n' * 40);
      expect(m['objetivo'], 'o' * 120);
      expect(m['dia_orden'], 3);
      expect(m['dias_semana'], 4);

      final vacios = metadatosProgramaSaneados(
        programaId: '   ',
        nivel: '',
        objetivo: null,
      );
      expect(vacios, isEmpty);
    });

    test('enteros: solo dentro de rango (sin clamp)', () {
      expect(metadatosProgramaSaneados(diaOrden: 0), isEmpty);
      expect(metadatosProgramaSaneados(diaOrden: 32), isEmpty);
      expect(metadatosProgramaSaneados(diaOrden: 1)['dia_orden'], 1);
      expect(metadatosProgramaSaneados(diaOrden: 31)['dia_orden'], 31);
      expect(metadatosProgramaSaneados(diasSemana: 0), isEmpty);
      expect(metadatosProgramaSaneados(diasSemana: 8), isEmpty);
      expect(metadatosProgramaSaneados(diasSemana: 1)['dias_semana'], 1);
      expect(metadatosProgramaSaneados(diasSemana: 7)['dias_semana'], 7);
    });

    test('la rutina expone sus metadatos ya saneados: lo '
        'inválido que viniera en la fila no se re-emite', () {
      final r = RutinaGymAdmin.fromJson({
        'id': 3,
        'nombre': 'X',
        'ficha_ids': ['f1'],
        'programa_id': 'ppl',
        'dia_orden': 99,
        'dias_semana': 9,
        'nivel': '  Avanzado ',
      });
      expect(r.metadatosPrograma, {
        'programa_id': 'ppl',
        'nivel': 'Avanzado',
      });
    });
  });

  group('RUT C-05 · emisión al guardar', () {
    final metaValida = metadatosProgramaSaneados(
      programaId: 'torso-pierna',
      nivel: 'Intermedio',
      objetivo: 'Hipertrofia',
      diaOrden: 1,
      diasSemana: 4,
    );

    test('contenidoJson SIN metadatos es la forma canónica '
        'de hoy, clave a clave', () {
      final json =
          RutinaGymAdmin.contenidoJson(ejercicios, 'Nota');
      expect(json, {
        'nota': 'Nota',
        'ejercicios': [
          {
            'ficha_id': 'f1',
            'series': [
              {'tipo': 'normal', 'reps_min': 10, 'reps_max': 10},
            ],
          },
        ],
      });
    });

    test('con programa y contenido, los 5 campos saneados '
        'viajan dentro de p_contenido', () {
      final c = contenidoGuardadoRutina(
        enviaContenido: true,
        ejercicios: ejercicios,
        nota: 'Nota',
        metadatos: metaValida,
      );
      expect(c, isNotNull);
      expect(c!['nota'], 'Nota');
      expect(c['ejercicios'], isList);
      expect(c['programa_id'], 'torso-pierna');
      expect(c['dia_orden'], 1);
      expect(c['nivel'], 'Intermedio');
      expect(c['objetivo'], 'Hipertrofia');
      expect(c['dias_semana'], 4);
    });

    test('sin programa y sin contenido: no viaja '
        'p_contenido (idéntico a hoy)', () {
      final c = contenidoGuardadoRutina(
        enviaContenido: false,
        ejercicios: ejercicios,
        nota: '',
        metadatos: const {},
      );
      expect(c, isNull);
    });

    test('sin programa pero con contenido: el contenido es '
        'el de hoy, sin claves de metadatos', () {
      final c = contenidoGuardadoRutina(
        enviaContenido: true,
        ejercicios: ejercicios,
        nota: '',
        metadatos: const {},
      );
      expect(c, isNotNull);
      for (final clave in [
        'programa_id',
        'dia_orden',
        'nivel',
        'objetivo',
        'dias_semana',
      ]) {
        expect(c!.containsKey(clave), isFalse, reason: clave);
      }
    });

    test('con programa pero SIN contenido que enviar (v1 '
        'intacta): viajan SOLO los metadatos, para que el '
        'guardado no se los arranque a la fila', () {
      final c = contenidoGuardadoRutina(
        enviaContenido: false,
        ejercicios: ejercicios,
        nota: '',
        metadatos: metaValida,
      );
      expect(c, {
        'programa_id': 'torso-pierna',
        'nivel': 'Intermedio',
        'objetivo': 'Hipertrofia',
        'dia_orden': 1,
        'dias_semana': 4,
      });
    });

    test('metadatos inválidos (saneados a vacío) equivalen '
        'a no tener programa', () {
      final invalidos = RutinaGymAdmin.fromJson({
        'id': 4,
        'nombre': 'Y',
        'ficha_ids': ['f1'],
        'programa_id': '   ',
        'dia_orden': 0,
        'dias_semana': 9,
      }).metadatosPrograma;
      expect(invalidos, isEmpty);
      final c = contenidoGuardadoRutina(
        enviaContenido: false,
        ejercicios: ejercicios,
        nota: '',
        metadatos: invalidos,
      );
      expect(c, isNull);
    });

    test('ida y vuelta: lo emitido se relee igual '
        '(fromJson del contenido emitido)', () {
      final c = contenidoGuardadoRutina(
        enviaContenido: true,
        ejercicios: ejercicios,
        nota: '',
        metadatos: metaValida,
      )!;
      final r = RutinaGymAdmin.fromJson({
        'id': 8,
        'nombre': 'Torso A',
        'ficha_ids': ['f1'],
        'contenido': c,
      });
      expect(r.metadatosPrograma, metaValida);
    });
  });
}
