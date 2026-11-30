/// CORR-GINT A-10 (G-INT-11, adjudicación del pase Neon
/// de integración de Gestión): la purga de fantasmas de
/// incidencias calcula los sobrantes en Dart y borra en
/// lotes de ≤500.
///
/// La versión SQL armaba un `NOT IN` con un '?' por cada
/// id visto: con ≥1.000 incidencias, un SQLite anterior
/// a 3.32 (límite de 999 variables) rompía la purga en
/// cada pasada completa, para siempre y en silencio de
/// cara al usuario. Y un null en la lista anulaba el
/// NOT IN entero.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';

void main() {
  group('fantasmasIncidencias', () {
    test('sobran los que el servidor ya no enseña', () {
      expect(
          fantasmasIncidencias(
            idsEspejo: ['a', 'b', 'c'],
            vistosServidor: {'a'},
            idsPendientesLocales: const [],
          ),
          ['b', 'c']);
    });

    test('el trabajo local pending protege su copia', () {
      expect(
          fantasmasIncidencias(
            idsEspejo: ['a', 'b'],
            vistosServidor: const {},
            idsPendientesLocales: ['b'],
          ),
          ['a']);
    });

    test('conjunto visto vacío: todo el espejo es '
        'fantasma salvo lo protegido', () {
      expect(
          fantasmasIncidencias(
            idsEspejo: ['a', 'b'],
            vistosServidor: const {},
            idsPendientesLocales: const [],
          ),
          ['a', 'b']);
    });

    test('los nulos se filtran y no anulan el cálculo', () {
      expect(
          fantasmasIncidencias(
            idsEspejo: ['a', null, 'b'],
            vistosServidor: {'a', null},
            idsPendientesLocales: [null],
          ),
          ['b']);
    });

    test('a escala real (>1.000 vistas) el cálculo no '
        'depende de ningún límite de variables SQL', () {
      final vistos = {for (var i = 0; i < 1500; i++) 'id-$i'};
      final espejo = [
        for (var i = 0; i < 1500; i++) 'id-$i',
        'fantasma-1',
        'fantasma-2',
      ];
      expect(
          fantasmasIncidencias(
            idsEspejo: espejo,
            vistosServidor: vistos,
            idsPendientesLocales: const [],
          ),
          ['fantasma-1', 'fantasma-2']);
    });
  });

  test('contrato de fuente: la purga borra en lotes y ya '
      'no arma el NOT IN con todos los vistos', () {
    final sync = File('lib/sync.dart').readAsStringSync();
    final i =
        sync.indexOf('Future<void> _purgarFantasmasIncidencias(');
    expect(i, isNonNegative);
    final fin = sync.indexOf('Future<int> _pullIncidenciasComentarios(', i);
    final cuerpo = sync.substring(i, fin > i ? fin : i + 3000);
    expect(cuerpo.contains('fantasmasIncidencias('), isTrue);
    expect(cuerpo.contains('i += 500'), isTrue,
        reason: 'el borrado va en lotes de ≤500 variables');
    expect(
        cuerpo.contains('List.filled(vistosServidor.length'),
        isFalse,
        reason: 'fuera el NOT IN con un ? por id visto');
  });
}
