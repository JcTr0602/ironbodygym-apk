/// Frente «Dinero honesto en pantalla» de la 1.37
/// (lista viva 137): cada grupo cita su fila.
///
/// - 137-07 (ADJ-22 F24): el mes de una liquidación es su
///   mes de negocio (La Habana), no el prefijo UTC crudo de
///   `creada_en` — la noche del 31 no cae en el mes siguiente.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/tiempo.dart';

void main() {
  group('137-07 · mesNegocioHabana', () {
    test('la noche del 31 (UTC del 1.º) pertenece al mes del 31', () {
      // 2026-11-01T03:30Z = 31 oct 23:30 en La Habana: el
      // prefijo crudo diría 2026-11; el mes de negocio es 10.
      expect(mesNegocioHabana('2026-11-01T03:30:00Z'), '2026-10');
    });

    test('el 1.º de madrugada habanera ya es el mes nuevo', () {
      // 2026-11-01T12:00Z = 1 nov 07:00 en La Habana.
      expect(mesNegocioHabana('2026-11-01T12:00:00Z'), '2026-11');
    });

    test('una fecha plana ya es fecha de negocio', () {
      expect(mesNegocioHabana('2026-10-15'), '2026-10');
      expect(
          mesNegocioHabana('2026-10-31T23:30:00-04:00'), '2026-10');
    });

    test('sin fecha válida no hay mes', () {
      expect(mesNegocioHabana(''), '');
      expect(mesNegocioHabana(null), '');
      expect(mesNegocioHabana('basura'), '');
      expect(mesNegocioHabana('2026-02-31T10:00:00Z'), '');
    });
  });
}
