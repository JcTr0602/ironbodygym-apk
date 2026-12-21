// 20×20 · Tramo 5 · Grupo 8 (fecha-de-inicio): S04-02 —
// retroceder más allá del mes en curso exige la
// confirmación que nombra el efecto en caja y nómina; la
// frontera es la función pura de inscribir.dart.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/inscribir.dart'
    show inicioExigeConfirmacionRetroceso;

void main() {
  test('dentro del mes en curso no exige confirmación', () {
    expect(
        inicioExigeConfirmacionRetroceso('2026-12-01', '2026-12-21'),
        isFalse);
    expect(
        inicioExigeConfirmacionRetroceso('2026-12-21', '2026-12-21'),
        isFalse);
    expect(
        inicioExigeConfirmacionRetroceso('2026-12-22', '2026-12-21'),
        isFalse);
  });

  test('un mes anterior (o un año anterior) sí la exige', () {
    expect(
        inicioExigeConfirmacionRetroceso('2026-11-30', '2026-12-01'),
        isTrue);
    expect(
        inicioExigeConfirmacionRetroceso('2025-12-15', '2026-12-21'),
        isTrue);
    expect(
        inicioExigeConfirmacionRetroceso('2026-01-01', '2026-12-21'),
        isTrue);
  });

  test('entradas cortas no exigen (sin dato no se inventa)', () {
    expect(inicioExigeConfirmacionRetroceso('', '2026-12-21'), isFalse);
    expect(inicioExigeConfirmacionRetroceso('2026-11', ''), isFalse);
  });
}
