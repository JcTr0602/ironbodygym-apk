/// ACT-153 A-09 (AUDITORIA_ACTIVIDAD_152 §1): el parser de
/// respaldo de montos del feed retira las anotaciones entre
/// paréntesis ANTES de sumar — un importe citado dentro de
/// una anotación no es un cobro. La suma compuesta legítima
/// (inscripción + venta, fuera de paréntesis) se conserva.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/actividad.dart';

void main() {
  group('ACT-153 A-09 · montosRespaldoActividad', () {
    test('el formato de la casa suma igual que siempre', () {
      final m = montosRespaldoActividad(
          'Cliente Siete — 2000 CUP (mensual, efectivo)');
      expect(m.$1, 2000);
      expect(m.$2, 0);
    });

    test('la suma compuesta fuera de paréntesis se conserva', () {
      final m = montosRespaldoActividad(
          'Inscripción 2000 CUP + Whey x1 — 30 USD (mensual, transferencia)');
      expect(m.$1, 2000);
      expect(m.$2, 30);
    });

    test('un importe dentro de una anotación NO suma', () {
      final m = montosRespaldoActividad(
          'Cliente Siete — 2000 CUP (antes 500 CUP, mensual, efectivo)');
      expect(m.$1, 2000);
      expect(m.$2, 0);
    });

    test('la tasa citada con moneda dentro del paréntesis no suma', () {
      final m = montosRespaldoActividad(
          'Venta — 30 USD (tasa 320 CUP)');
      expect(m.$1, 0);
      expect(m.$2, 30);
    });

    test('sin importes fuera de paréntesis: cero, sin inventar', () {
      final m = montosRespaldoActividad('Edición de ficha (sin cobro)');
      expect(m.$1, 0);
      expect(m.$2, 0);
    });

    test('los miles con punto se parsean como siempre', () {
      final m = montosRespaldoActividad('Pago — 1.500 CUP (mensual)');
      expect(m.$1, 1500);
    });
  });
}
