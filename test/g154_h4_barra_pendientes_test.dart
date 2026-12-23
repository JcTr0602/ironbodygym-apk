/// 1.54 (banco 1.53, H4): la barra de pendientes del
/// entrenador nombra cada estado con su conteo; la op
/// RECHAZADA ya no cae en «esperando conexión».
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/actividad.dart';

void main() {
  group('textoBarraPendientesEntrenador', () {
    test('solo rechazadas: «1 rechazada»', () {
      expect(
        textoBarraPendientesEntrenador(
            esperando: 0, error: 0, revision: 0, rechazadas: 1),
        '1 rechazada',
      );
    });

    test('varias rechazadas en plural', () {
      expect(
        textoBarraPendientesEntrenador(
            esperando: 0, error: 0, revision: 0, rechazadas: 3),
        '3 rechazadas',
      );
    });

    test('solo esperando, singular y plural', () {
      expect(
        textoBarraPendientesEntrenador(
            esperando: 1, error: 0, revision: 0, rechazadas: 0),
        '1 esperando conexión',
      );
      expect(
        textoBarraPendientesEntrenador(
            esperando: 2, error: 0, revision: 0, rechazadas: 0),
        '2 esperando conexión',
      );
    });

    test('orden fijo: esperando · error · a revisar · rechazada', () {
      expect(
        textoBarraPendientesEntrenador(
            esperando: 2, error: 1, revision: 3, rechazadas: 1),
        '2 esperando conexión · 1 en error · 3 a revisar · 1 rechazada',
      );
    });

    test('sin pendientes: texto vacío', () {
      expect(
        textoBarraPendientesEntrenador(
            esperando: 0, error: 0, revision: 0, rechazadas: 0),
        '',
      );
    });

    test('error y revisión sin esperando ni rechazadas', () {
      expect(
        textoBarraPendientesEntrenador(
            esperando: 0, error: 2, revision: 1, rechazadas: 0),
        '2 en error · 1 a revisar',
      );
    });
  });
}
