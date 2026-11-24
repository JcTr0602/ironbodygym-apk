/// 1.39 G8-01 (consolidado nº10, dinero): el pendiente del
/// detalle del entrenador suma SOLO efectivo no liquidado y
/// nunca cobros del dueño; cortesías/promos y cuentas de
/// prueba quedan fuera como cobro.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/detalle_entrenador.dart';

void main() {
  group('sumaPendienteDetalle', () {
    test('transferencia pendiente NO suma', () {
      expect(
          sumaPendienteDetalle(
              {'entregado': 0, 'metodo': 'transferencia'},
              esDiario: false,
              cubiertoLiquidacion: false,
              cobradorEsDueno: false),
          isFalse);
    });
    test('efectivo pendiente sí suma', () {
      expect(
          sumaPendienteDetalle({'entregado': 0, 'metodo': 'efectivo'},
              esDiario: false,
              cubiertoLiquidacion: false,
              cobradorEsDueno: false),
          isTrue);
    });
    test('efectivo ya liquidado NO suma', () {
      expect(
          sumaPendienteDetalle({'entregado': 0, 'metodo': 'efectivo'},
              esDiario: false,
              cubiertoLiquidacion: true,
              cobradorEsDueno: false),
          isFalse);
    });
    test('CAMPO-15: efectivo del dueño nunca es pendiente', () {
      expect(
          sumaPendienteDetalle({'entregado': 0, 'metodo': 'efectivo'},
              esDiario: false,
              cubiertoLiquidacion: false,
              cobradorEsDueno: true),
          isFalse);
    });
    test('diario por transferencia NO suma; en efectivo sí', () {
      expect(
          sumaPendienteDetalle({'entregado': 0, 'metodo': 'transferencia'},
              esDiario: true,
              cubiertoLiquidacion: false,
              cobradorEsDueno: false),
          isFalse);
      expect(
          sumaPendienteDetalle({'entregado': 0, 'metodo': 'efectivo'},
              esDiario: true,
              cubiertoLiquidacion: false,
              cobradorEsDueno: false),
          isTrue);
    });
    test('entregado no suma en ningún caso', () {
      expect(
          sumaPendienteDetalle({'entregado': 1, 'metodo': 'efectivo'},
              esDiario: false,
              cubiertoLiquidacion: false,
              cobradorEsDueno: false),
          isFalse);
    });
  });

  group('pagoExcluidoDetalle', () {
    test('cortesía y promo fuera; efectivo de cliente real dentro', () {
      expect(
          pagoExcluidoDetalle({'metodo': 'cortesia', 'cliente_id': 5},
              cuentasPrueba: const {}),
          isTrue);
      expect(
          pagoExcluidoDetalle({'metodo': 'promo', 'cliente_id': 5},
              cuentasPrueba: const {}),
          isTrue);
      expect(
          pagoExcluidoDetalle({'metodo': 'efectivo', 'cliente_id': 5},
              cuentasPrueba: const {}),
          isFalse);
    });
    test('cuenta de prueba fuera aunque pague en efectivo', () {
      expect(
          pagoExcluidoDetalle({'metodo': 'efectivo', 'cliente_id': 239},
              cuentasPrueba: const {238, 239, 241}),
          isTrue);
    });
  });
}
