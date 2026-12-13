/// Oleada 6-2 · A10-21·e — detallesDeOp compone quién y
/// cuánto para las ops de dinero que no tenían rama
/// (pago_mensualidad, venta_servicio, liquidar_caja,
/// saldar_fiado_suplemento, cobrar_reserva).
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/cola.dart';

Map<String, dynamic> _op(String tipo, Map<String, dynamic> payload) =>
    {'tipo': tipo, 'payload': jsonEncode(payload)};

void main() {
  test('A10-21·e · pago_mensualidad muestra monto y método', () async {
    final d = await detallesDeOp(_op('pago_mensualidad',
        {'monto': 4000, 'metodo': 'efectivo', 'fecha': '2026-12-10'}));
    expect(d.join(' · '), contains('4.000'));
    expect(d.join(' · '), contains('Efectivo'));
  });

  test('A10-21·e · venta_servicio y liquidar_caja no salen vacíos',
      () async {
    final v = await detallesDeOp(_op('venta_servicio',
        {'servicio_nombre': 'Masaje', 'total': 1500}));
    expect(v, isNotEmpty);
    expect(v.join(' · '), contains('Masaje'));
    final l = await detallesDeOp(
        _op('liquidar_caja', {'monto': 9000, 'metodo': 'transferencia'}));
    expect(l, isNotEmpty);
    expect(l.join(' · '), contains('9.000'));
  });

  test('A10-21·e · saldar fiado y cobrar reserva muestran monto',
      () async {
    expect(
        (await detallesDeOp(
                _op('saldar_fiado_suplemento', {'monto': 800})))
            .join(' · '),
        contains('800'));
    expect(
        (await detallesDeOp(_op('cobrar_reserva', {'total': 2000})))
            .join(' · '),
        contains('2.000'));
  });
}
