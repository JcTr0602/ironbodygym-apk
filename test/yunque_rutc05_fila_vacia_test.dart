/// YUNQUE 1.40 · S-C1 — la fila con la clave en '' NO debe
/// sombrear el metadato que vive en el contenido.
///
/// `RutinaGymAdmin.fromJson` lee los metadatos de programa
/// «primero de la fila y luego del contenido» (RUT C-05).
/// Con la lectura original (`j[clave] ?? contenido[clave]`),
/// una clave de fila presente pero VACÍA ('') ganaba al
/// contenido y el metadato se perdía en silencio al
/// re-emitir: el programa quedaba desvinculado de su rutina
/// en el siguiente guardado. La lectura correcta trata ''
/// (y blancos) como AUSENCIA y cae al contenido.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/editor_rutinas_gym.dart';

Map<String, dynamic> _fila({
  Map<String, dynamic> fila = const {},
  Map<String, dynamic> contenido = const {},
}) =>
    {
      'id': 7,
      'nombre': 'Rutina Yunque',
      'ficha_ids': const [],
      ...fila,
      'contenido': {
        'nota': '',
        'ejercicios': const [],
        ...contenido,
      },
    };

void main() {
  test('S-C1: fila en \'\' no sombrea el metadato del contenido',
      () {
    final r = RutinaGymAdmin.fromJson(_fila(
      fila: const {
        'programa_id': '',
        'nivel': '',
        'objetivo': '',
        'dia_orden': '',
        'dias_semana': '',
      },
      contenido: const {
        'programa_id': 'prog-fuerza',
        'nivel': 'intermedio',
        'objetivo': 'hipertrofia',
        'dia_orden': 3,
        'dias_semana': 4,
      },
    ));
    expect(r.programaId, 'prog-fuerza');
    expect(r.nivel, 'intermedio');
    expect(r.objetivo, 'hipertrofia');
    expect(r.diaOrden, 3);
    expect(r.diasSemana, 4);
    // Y lo leído se re-emite: el metadato sobrevive al guardado.
    expect(r.metadatosPrograma['programa_id'], 'prog-fuerza');
    expect(r.metadatosPrograma['dia_orden'], 3);
  });

  test('S-C1: la fila con valor real sigue ganando al contenido',
      () {
    final r = RutinaGymAdmin.fromJson(_fila(
      fila: const {'programa_id': 'prog-fila', 'dia_orden': 1},
      contenido: const {'programa_id': 'prog-contenido', 'dia_orden': 5},
    ));
    expect(r.programaId, 'prog-fila');
    expect(r.diaOrden, 1);
  });

  test('S-C1: fila en \'\' y sin contenido = sin metadato', () {
    final r = RutinaGymAdmin.fromJson(_fila(
      fila: const {'programa_id': '', 'dia_orden': ''},
    ));
    expect(r.programaId, isNull);
    expect(r.diaOrden, isNull);
    expect(r.metadatosPrograma, isEmpty);
  });
}
