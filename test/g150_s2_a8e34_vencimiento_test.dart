// 1.50 A8e-34: temporizador al próximo vencimiento en Reservas.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/reservas.dart';

void main() {
  final ahora = DateTime(2026, 12, 13, 10, 0);
  test('el próximo vencimiento futuro manda; pasados y nulos no', () {
    final d = hastaProximoVencimientoReservas([
      ahora.add(const Duration(hours: 3)),
      ahora.add(const Duration(minutes: 45)),
      ahora.subtract(const Duration(minutes: 5)),
      null,
    ], ahora);
    expect(d, const Duration(minutes: 45));
  });
  test('sin vencimientos futuros no hay temporizador', () {
    expect(
        hastaProximoVencimientoReservas(
            [ahora.subtract(const Duration(days: 1)), null], ahora),
        isNull);
    expect(hastaProximoVencimientoReservas(const [], ahora), isNull);
  });
}
