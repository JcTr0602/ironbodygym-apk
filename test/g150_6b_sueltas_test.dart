/// Gestión 1.50 · Oleada 6B — piezas sueltas del Saco 1
/// (A3a-17 y A2-07·C).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('A3a-17 · MUERTA: la guarda D-02 ya vive en '
      'pendienteEntregaUsd', () {
    final negocio = File('lib/negocio.dart').readAsStringSync();
    test('el bucle de ops de pendienteEntregaUsd corta con '
        '_fiadoDeOpYaSaldadoEnEspejo antes de sumar _montoUsdOp, '
        'como la gemela CUP', () {
      final i = negocio.indexOf('Future<double> pendienteEntregaUsd(');
      expect(i, isNonNegative);
      final tramo = negocio.substring(i, i + 3200);
      final iGuarda = tramo.indexOf('_fiadoDeOpYaSaldadoEnEspejo');
      final iSuma = tramo.indexOf('total += _montoUsdOp(op);');
      expect(iGuarda, isNonNegative,
          reason: 'la guarda D-02 debe estar en el bucle USD');
      expect(iSuma, greaterThan(iGuarda),
          reason: 'la guarda va ANTES de sumar la op');
      expect(tramo, contains("== 'saldar_fiado_suplemento'"));
      // La gemela CUP conserva su guarda (las dos vías).
      expect('_fiadoDeOpYaSaldadoEnEspejo'.allMatches(negocio).length,
          greaterThanOrEqualTo(3),
          reason: 'definición + gemela CUP + bucle USD');
    });
  });
}
