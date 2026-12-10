/// P-GES-07 (1.48): las confirmaciones de dinero nombran
/// persona, importe y el antes → después del pendiente.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart';

void main() {
  group('fraseConfirmacionEntrega', () {
    test('un entrenador: nombre, importe, conteo y '
        'antes → después', () {
      final f = fraseConfirmacionEntrega(
        nombre: 'Gabriel',
        totalCup: 12500,
        nCobros: 6,
      );
      expect(f, contains('Gabriel'));
      expect(f, contains('12.500 CUP'));
      expect(f, contains('6 cobros'));
      expect(f, contains('pasa de 12.500 CUP a 0'));
    });

    test('con USD lo nombra aparte, nunca sumado', () {
      final f = fraseConfirmacionEntrega(
        nombre: 'Duany',
        totalCup: 4000,
        totalUsd: 25,
        nCobros: 1,
      );
      expect(f, contains('1 cobro'));
      expect(f, contains('25 USD'));
    });

    test('confirmar todo: número de entrenadores y total', () {
      final f = fraseConfirmacionEntrega(
        nombre: 'todos',
        totalCup: 40000,
        nCobros: 20,
        nEntrenadores: 3,
      );
      expect(f, contains('TODOS los entrenadores (3)'));
      expect(f, contains('40.000 CUP'));
      expect(f, contains('El pendiente de todos pasa de'));
    });
  });
}
