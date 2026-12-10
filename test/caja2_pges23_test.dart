/// P-GES-23 (Gestión 1.48, residuos F-CAJA-2): la
/// confirmación de «Otra igual» nombra producto e importe —
/// el importe sale de [importeRepeticionOtraIgual] a precios
/// vigentes por método — y la vía sin-resolver del cierre
/// nombra el turno objetivo con [etiquetaTurnoObjetivo].
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/servicios.dart';
import 'package:ironbody_gym/ui/cierre_turno.dart';

void main() {
  group('P-GES-23 importeRepeticionOtraIgual', () {
    final ajustes = <String, dynamic>{
      'servicio_precio_sin_agua': 600,
      'servicio_precio_con_agua': 900,
      'servicio_precio_agua': 300,
    };

    test('simple: cantidad × precio del tipo y método', () {
      expect(
          importeRepeticionOtraIgual(
              {'forma': 'simple', 'tipo': 'dosis_con_agua', 'cantidad': 2, 'metodo': 'efectivo'},
              ajustes),
          1800);
      expect(
          importeRepeticionOtraIgual(
              {'forma': 'simple', 'tipo': 'agua_suelta', 'cantidad': 3, 'metodo': 'efectivo'},
              ajustes),
          900);
    });

    test('múltiple: sin agua y con agua se valoran por separado', () {
      // 4 dosis, 1 con agua: 3×600 + 1×900.
      expect(
          importeRepeticionOtraIgual(
              {'forma': 'multiple', 'dosis_n': 4, 'pomos_m': 1, 'metodo': 'efectivo'},
              ajustes),
          2700);
    });

    test('el precio es el del MÉTODO de la venta', () {
      final porMetodo = <String, dynamic>{
        'servicio_precios_metodo': {
          'racion': {'efectivo': 600, 'transferencia': 700},
        },
      };
      expect(
          importeRepeticionOtraIgual(
              {'forma': 'simple', 'tipo': 'dosis_sin_agua', 'cantidad': 1, 'metodo': 'transferencia'},
              porMetodo),
          700);
      expect(
          importeRepeticionOtraIgual(
              {'forma': 'simple', 'tipo': 'dosis_sin_agua', 'cantidad': 1, 'metodo': 'efectivo'},
              porMetodo),
          600);
    });

    test('Casa no cobra: importe 0', () {
      expect(
          importeRepeticionOtraIgual(
              {'forma': 'simple', 'tipo': 'dosis_sin_agua', 'cantidad': 5, 'metodo': 'efectivo', 'casa': true},
              ajustes),
          0);
    });
  });

  group('P-GES-23 etiquetaTurnoObjetivo', () {
    test('nombra fecha y franja del turno sin resolver', () {
      expect(
          etiquetaTurnoObjetivo(
              {'fecha_turno': '2026-12-09', 'turno': 'manana'}),
          '09/12/2026 · franja de la mañana');
      expect(
          etiquetaTurnoObjetivo(
              {'fecha_turno': '2026-12-08', 'turno': 'tarde'}),
          '08/12/2026 · franja de la tarde');
    });

    test('franja desconocida: solo la fecha, sin inventar', () {
      expect(
          etiquetaTurnoObjetivo(
              {'fecha_turno': '2026-12-08', 'turno': 'sin_franja'}),
          '08/12/2026');
    });
  });
}
