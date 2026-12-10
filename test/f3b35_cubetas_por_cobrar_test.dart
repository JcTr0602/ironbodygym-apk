// 1.48 (F3B-35): las cubetas del desglose del héroe de
// «Por cobrar» son botón SOLO con importe verificado:
// en cero, cargando o en fallo nunca son botón.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/por_cobrar.dart';

void main() {
  group('F3B-35 · cubetasTocablesPorCobrar', () {
    test('ambas con importe: ambas botón', () {
      final r = cubetasTocablesPorCobrar(
        vencidos: 1500,
        vencidosFallo: false,
        fiadosCup: 800,
        fiadosUsd: 0,
        fiadosFallo: false,
      );
      expect(r.vencidos, isTrue);
      expect(r.fiados, isTrue);
    });

    test('cubeta en cero nunca es botón', () {
      final r = cubetasTocablesPorCobrar(
        vencidos: 0,
        vencidosFallo: false,
        fiadosCup: 800,
        fiadosUsd: 0,
        fiadosFallo: false,
      );
      expect(r.vencidos, isFalse);
      expect(r.fiados, isTrue);
    });

    test('cargando (null) no es botón', () {
      final r = cubetasTocablesPorCobrar(
        vencidos: null,
        vencidosFallo: false,
        fiadosCup: null,
        fiadosUsd: null,
        fiadosFallo: false,
      );
      expect(r.vencidos, isFalse);
      expect(r.fiados, isFalse);
    });

    test('en fallo no es botón aunque hubiera cifra', () {
      final r = cubetasTocablesPorCobrar(
        vencidos: 1500,
        vencidosFallo: true,
        fiadosCup: 800,
        fiadosUsd: 0,
        fiadosFallo: true,
      );
      expect(r.vencidos, isFalse);
      expect(r.fiados, isFalse);
    });

    test('fiados solo en USD sí tiene importe', () {
      final r = cubetasTocablesPorCobrar(
        vencidos: 0,
        vencidosFallo: false,
        fiadosCup: 0,
        fiadosUsd: 25,
        fiadosFallo: false,
      );
      expect(r.vencidos, isFalse);
      expect(r.fiados, isTrue);
    });

    test('fiados sin foto (cup null) no es botón ni con USD suelto', () {
      final r = cubetasTocablesPorCobrar(
        vencidos: 10,
        vencidosFallo: false,
        fiadosCup: null,
        fiadosUsd: 25,
        fiadosFallo: false,
      );
      expect(r.fiados, isFalse);
    });
  });
}
