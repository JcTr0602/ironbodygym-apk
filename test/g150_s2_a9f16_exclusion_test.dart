// 1.50 A9f-16: pagoExcluidoDetalle dentro del cobrado por entrenador.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/historial_entrenador.dart';

Map<String, dynamic> _pago(int cid, double monto, [String metodo = 'efectivo']) =>
    {
      'cliente_id': cid,
      'monto': monto,
      'metodo': metodo,
      'registrado_por_nombre': 'Duany',
      'fecha': '2026-12-10',
    };

void main() {
  test('prueba, cortesía y promo quedan fuera; el resto suma', () {
    final agg = agregarCobradoPorEntrenador(
      [
        _pago(10, 4000),
        _pago(238, 4000), // cuenta de prueba
        _pago(11, 0, 'cortesia'),
        _pago(12, 0, 'promo'),
      ],
      const {},
      const {},
      cuentasPrueba: const {238, 239, 241},
    );
    final total =
        agg.cobrado.values.fold<double>(0, (a, b) => a + b);
    expect(total, 4000);
    expect(agg.numPagos.values.fold<int>(0, (a, b) => a + b), 1);
  });
  test('sin cuentasPrueba el comportamiento es el de siempre', () {
    final agg = agregarCobradoPorEntrenador(
      [_pago(238, 4000)],
      const {},
      const {},
    );
    expect(agg.cobrado.values.fold<double>(0, (a, b) => a + b), 4000);
  });
}
