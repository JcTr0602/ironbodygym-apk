// 1.50 A8e-17: el normalizador único de una venta del
// historial — total derivado, ids y moneda normalizada.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/historial_ventas.dart';

void main() {
  test('total explícito manda; sin total, precio x cantidad', () {
    final a = ventaHistorialNormalizada(
        {'id': 3, 'precio': 100, 'cantidad': 2, 'total': 250});
    expect(a.total, 250.0);
    final b = ventaHistorialNormalizada(
        {'id': 3, 'precio': 100, 'cantidad': 2});
    expect(b.total, 200.0);
  });

  test('ids y moneda', () {
    final n = ventaHistorialNormalizada({
      'suplemento_id': '9',
      'fiado_cliente_id': 44,
      'moneda': 'usd',
    });
    expect(n.suplementoId, 9);
    expect(n.clienteId, 44);
    expect(n.moneda, 'USD');
    final cup = ventaHistorialNormalizada({});
    expect(cup.moneda, 'CUP');
    expect(cup.precio, 0.0);
  });

  test('totales usan el normalizador (USD y CUP separados)', () {
    final t = totalesHistorialVentas([
      {'id': 1, 'precio': 100, 'cantidad': 1, 'moneda': 'CUP'},
      {'id': 2, 'precio': 10, 'cantidad': 3, 'moneda': 'USD'},
    ], const {}, esDueno: true);
    expect(t.cup, 100.0);
    expect(t.usd, 30.0);
  });
}
