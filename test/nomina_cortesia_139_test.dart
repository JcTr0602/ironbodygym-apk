/// 1.39 (G-B-02, pieza compañera de la tanda de servidor
/// «Integridad de precios y pagos» del 2026-11-22): la gemela
/// de la app de la exclusión que el servidor ya aplica en
/// `pagaron_mes_canonico`.
///
/// En la base entregada (1.38), `NominaCalc.esPagoMensualidad`
/// excluía la `promo` por método pero NO la `cortesia`: una
/// fila de cortesía con monto > 0 (la «fila fantasma» que la
/// tanda de servidor ya no deja crear por edición, pero que
/// el juez de la app debe rechazar igual, como hace el del
/// servidor) contaba como mensualidad pagada y generaba los
/// 150 CUP de nómina. La cortesía es un regalo: no es
/// mensualidad pagada ni ingreso, tenga el monto que tenga.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/nomina_calc.dart';

void main() {
  group('1.39 G-B-02 · esPagoMensualidad excluye la cortesía', () {
    test('cortesia mensual con monto NO cuenta (fila fantasma)', () {
      expect(
          NominaCalc.esPagoMensualidad({
            'periodo': 'mensual',
            'metodo': 'cortesia',
            'monto': 2000,
          }),
          isFalse,
          reason: 'la cortesía no es una mensualidad pagada, '
              'aunque la fila traiga monto');
    });

    test('cortesia sin periodo (default mensual) con monto NO cuenta',
        () {
      expect(
          NominaCalc.esPagoMensualidad(
              {'metodo': 'cortesia', 'monto': 2000}),
          isFalse);
    });

    test('cortesia personalizada de 30+ días con monto NO cuenta', () {
      expect(
          NominaCalc.esPagoMensualidad({
            'periodo': 'personalizado',
            'dias': 30,
            'metodo': 'cortesia',
            'monto': 1000,
          }),
          isFalse,
          reason: 'el filtro por método manda en TODAS las ramas, '
              'como el de la promo desde 1.15 (N3)');
    });

    test('cortesia de oferta (tipo:) con monto NO cuenta', () {
      expect(
          NominaCalc.esPagoMensualidad({
            'periodo': 'tipo:oferta50',
            'dias': 30,
            'metodo': 'cortesia',
            'monto': 1000,
          }),
          isFalse);
    });

    test('cortesia con monto String numérico NO cuenta', () {
      expect(
          NominaCalc.esPagoMensualidad({
            'periodo': 'mensual',
            'metodo': 'cortesia',
            'monto': '2000',
          }),
          isFalse);
    });

    test('cortesia con monto 0 sigue fuera (control)', () {
      expect(
          NominaCalc.esPagoMensualidad(
              {'periodo': 'mensual', 'metodo': 'cortesia', 'monto': 0}),
          isFalse);
    });

    test('controles sanos: el cobro real sigue contando', () {
      expect(
          NominaCalc.esPagoMensualidad({
            'periodo': 'mensual',
            'metodo': 'efectivo',
            'monto': 2000,
          }),
          isTrue);
      expect(
          NominaCalc.esPagoMensualidad({
            'periodo': 'mensual',
            'metodo': 'transferencia',
            'monto': 2500,
          }),
          isTrue);
      // La promo sigue fuera (regresión del filtro de 1.15).
      expect(
          NominaCalc.esPagoMensualidad({
            'periodo': 'mensual',
            'metodo': 'promo',
            'monto': 2000,
          }),
          isFalse);
    });
  });
}
