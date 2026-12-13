// 1.50 A5a-28: método ausente/desconocido no suma como efectivo.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/caja_dia.dart';

MovimientoCajaDia _mov(String metodo, double monto) => MovimientoCajaDia(
      tipo: TipoMovimientoCajaDia.pago,
      subtipo: 'pago',
      opUuid: 'u-$metodo-$monto',
      metodo: metodo,
      moneda: 'CUP',
      monto: monto,
      fecha: '2026-12-13',
      telegramId: 1,
      clienteId: 1,
      descripcion: 'x',
      origen: OrigenMovimientoCajaDia.espejo,
    );

void main() {
  test('clasificador: solo el texto explícito clasifica', () {
    expect(metodoCajaDiaDe({'metodo': 'efectivo'}), 'efectivo');
    expect(metodoCajaDiaDe({'metodo': ' Transferencia '}), 'transferencia');
    expect(metodoCajaDiaDe({}), 'sin_clasificar');
    expect(metodoCajaDiaDe({'metodo': 'tarjeta'}), 'sin_clasificar');
    expect(metodoCajaDiaDe({'metodo': ''}), 'sin_clasificar');
  });
  test('totales: lo sin clasificar no suma a ningún cubo', () {
    final t = totalesCajaDia(
        [_mov('efectivo', 100), _mov('sin_clasificar', 500), _mov('transferencia', 50)]);
    expect(t.efectivoCup, 100);
    expect(t.transferenciaCup, 50);
    expect(
        movimientosSinClasificarCajaDia([_mov('sin_clasificar', 500)]).length,
        1);
  });
  test('conversores espejo/cola usan el clasificador', () {
    final m = movimientoPagoEspejoCajaDia(
      {'monto': 200, 'metodo': 'tarjeta', 'fecha': '2026-12-13'},
      anuladosEnCola: const {},
      casas: const {},
    );
    expect(m!.metodo, 'sin_clasificar');
    final s = movimientoServicioEspejoCajaDia(
      {'precio_unitario': 100, 'fecha': '2026-12-13'},
      idsReversadas: const {},
    );
    // cantidad ausente en servicio espejo y cola ya valían 0
    // en ambos caminos (DIN2-3-06): sin importe no hay mov.
    expect(s, isNull);
  });
}
