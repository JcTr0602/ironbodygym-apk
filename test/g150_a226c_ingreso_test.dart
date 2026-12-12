// 1.50 · A2-26·C — filaIngresoDesdeEspejo tolerante: la rama
// servicio_ventas (y los importes de las demás) ya no lanzan
// con valores no canónicos (bool/texto).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque2_resto.dart';

void main() {
  test('servicio_ventas con casa bool y precio/cantidad texto', () {
    final f = filaIngresoDesdeEspejo('servicio_ventas', {
      'fecha': '2026-12-01',
      'casa': true,
      'precio_unitario': 600,
      'cantidad': 1,
    });
    expect(f, isNull, reason: 'casa bool también excluye');
    final g = filaIngresoDesdeEspejo('servicio_ventas', {
      'fecha': '2026-12-01',
      'casa': 0,
      'precio_unitario': '600',
      'cantidad': '2',
      'tipo': 'dosis',
    });
    expect(g, isNotNull);
    expect(g!.monto, 1200);
  });

  test('pagos con monto texto y suplementos con total texto', () {
    final p = filaIngresoDesdeEspejo('pagos', {
      'fecha': '2026-12-01',
      'monto': '4000',
    });
    expect(p!.monto, 4000);
    final s = filaIngresoDesdeEspejo('ventas_suplementos', {
      'fecha': '2026-12-01',
      'total': '2500',
    });
    expect(s!.monto, 2500);
  });

  test('canónico intacto', () {
    final g = filaIngresoDesdeEspejo('servicio_ventas', {
      'fecha': '2026-12-01',
      'casa': 1,
      'precio_unitario': 600,
      'cantidad': 1,
    });
    expect(g, isNull);
  });
}
