// 1.50 A8a-18: una op pendiente SIN op_uuid no se cree ya
// espejada por el '' de una fila espejo sin UUID.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/servicios.dart';

void main() {
  test('venta pendiente sin UUID descuenta el saldo del lote', () {
    final saldo = saldoLoteDesde(
      lote: {'id': 1, 'dosis_iniciales': 10, 'dosis_repuestas': 0},
      ventasEspejo: [
        // Fila espejo sin op_uuid: antes metía '' en el set.
        {'id': 50, 'cantidad': 2, 'lote_id': 1},
      ],
      salidasEspejo: const [],
      opsPendientes: [
        {
          // Sin op_uuid: no debe tratarse como espejada.
          'tipo': 'venta_servicio',
          'payload': jsonEncode({'lote_id': 1, 'cantidad': 3}),
        },
      ],
    );
    // 10 - 2 (espejo) - 3 (pendiente sin UUID) = 5.
    expect(saldo, 5);
  });

  test('venta pendiente con UUID ya espejado no descuenta dos veces',
      () {
    final saldo = saldoLoteDesde(
      lote: {'id': 1, 'dosis_iniciales': 10, 'dosis_repuestas': 0},
      ventasEspejo: [
        {'id': 50, 'cantidad': 2, 'lote_id': 1, 'op_uuid': 'u-1'},
      ],
      salidasEspejo: const [],
      opsPendientes: [
        {
          'op_uuid': 'u-1',
          'tipo': 'venta_servicio',
          'payload': jsonEncode({'lote_id': 1, 'cantidad': 2}),
        },
      ],
    );
    expect(saldo, 8);
  });
}
