/// F3B-19 (1.48): el estado de una solicitud de plan se
/// dice en palabras, sin códigos internos.
/// F3B-20 (1.48): el primer ejercicio con error de la
/// rutina es el que la barra de publicar despliega —
/// con la misma regla que el mensaje de validación.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/editor_rutinas_gym.dart';
import 'package:ironbody_gym/ui/planes_pendientes.dart';

void main() {
  group('F3B-19 · estadoPlanEnPalabras', () {
    test('ningún código interno llega a la ventana', () {
      expect(estadoPlanEnPalabras(null), 'Sin borrador todavía');
      expect(estadoPlanEnPalabras('pedido'), 'Esperando a la IA');
      expect(estadoPlanEnPalabras('listo'),
          'Borrador listo para revisar');
      expect(estadoPlanEnPalabras('fallo'),
          'La IA no pudo armar el borrador');
      // El código crudo no se pinta tal cual («armando» sí
      // es palabra natural en su frase, no el código).
      for (final crudo in ['pedido', 'listo', 'fallo']) {
        expect(estadoPlanEnPalabras(crudo), isNot(equals(crudo)));
      }
      expect(estadoPlanEnPalabras('armando'),
          'La IA está armando el borrador');
    });
  });

  group('F3B-20 · indicePrimerEjercicioConError', () {
    EjercicioGymAdmin ej(List<SerieGymAdmin> series) =>
        EjercicioGymAdmin(fichaId: 'f', series: series);
    SerieGymAdmin ok() =>
        const SerieGymAdmin(tipo: 'normal', repsMin: 8, repsMax: 12);

    test('todo publicable → -1, en acuerdo con la validación', () {
      final lista = [ej([ok()]), ej([ok(), ok()])];
      expect(indicePrimerEjercicioConError(lista), -1);
      expect(
          errorValidacionSeriesRutina(lista, tituloDe: (id) => id),
          isNull);
    });

    test('señala el ejercicio del primer problema, no otro', () {
      final lista = [
        ej([ok()]),
        ej([const SerieGymAdmin(tipo: 'normal', repsMin: 0)]),
        ej([const SerieGymAdmin(tipo: 'normal', repsMin: 8, repsMax: 4)]),
      ];
      expect(indicePrimerEjercicioConError(lista), 1);
      expect(
          errorValidacionSeriesRutina(lista, tituloDe: (id) => id),
          contains('serie 1'));
    });

    test('el tope de series también cuenta como error', () {
      final lista = [
        ej([for (var i = 0; i <= kMaxSeriesPorEjercicioRutina; i++) ok()]),
      ];
      expect(indicePrimerEjercicioConError(lista), 0);
    });
  });
}
