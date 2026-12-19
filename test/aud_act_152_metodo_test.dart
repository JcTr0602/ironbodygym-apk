/// Auditoría de Actividad 1.52 (AUDITORIA_ACTIVIDAD_152.md)
/// — A-07: metodoDeActividad recorre TODOS los grupos entre
/// paréntesis del detalle: un alias «(RC)» previo no tapa
/// el «(mensual, transferencia)» que viene después (con
/// firstMatch el método salía '' y la fila parecía de
/// efectivo, y la tarjeta de recibo podía no ofrecerse).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/actividad.dart';

void main() {
  group('AUD-ACT-152 A-07 · metodoDeActividad', () {
    test('un alias «(RC)» antes no tapa la transferencia', () {
      // El ejemplo canónico del propio código: el detalle
      // trae paréntesis previos al grupo del método. Con
      // firstMatch el método salía '' y la fila parecía de
      // efectivo (y la tarjeta de recibo podía no ofrecerse).
      expect(
          metodoDeActividad('Nombre (RC) x1 — 30 USD (tasa 1) '
              '· Pago (mensual, transferencia)'),
          'Transferencia');
    });

    test('el método del primer grupo sigue mandando', () {
      expect(
          metodoDeActividad(
              'Cliente Siete — 2000 CUP (mensual, efectivo)'),
          'Efectivo');
      expect(
          metodoDeActividad(
              'Cliente Siete — 2000 CUP (mensual, transferencia)'),
          'Transferencia');
    });

    test('sin método en ningún grupo: vacío (USD no es método)',
        () {
      expect(metodoDeActividad('Whey x1 — 30 USD (tasa 320)'), '');
      expect(metodoDeActividad('Sin paréntesis'), '');
    });
  });
}
