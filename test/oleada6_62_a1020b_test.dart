/// Oleada 6-2 · A10-20·b — parsearRegistroEnviosHoy tolera
/// valores textuales en ids/conteos/teléfono sin perder el
/// registro entero del día.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/avisos_automaticos.dart';

void main() {
  test('A10-20·b · fila textual no aborta el registro', () {
    final reg = parsearRegistroEnviosHoy({
      'ok': true,
      'resumen': {'vencimiento': '3'},
      'envios': [
        {
          'tipo': 'vencimiento',
          'estado': 'enviado',
          'nombre': 'Ana',
          'cliente_id': '42',
          'telefono': 51234567,
          'motivo': 'vence hoy',
          'emisor': 'sistema',
          'fecha_envio': '2026-12-13T07:00:00',
        },
        {
          'tipo': 'recibo',
          'estado': 'enviado',
          'nombre': 'Luis',
          'cliente_id': 7,
        },
      ],
    });
    expect(reg, isNotNull);
    expect(reg!.resumen['vencimiento'], 3);
    expect(reg.envios, hasLength(2));
    expect(reg.envios.first.clienteId, 42);
    expect(reg.envios.first.telefono, '51234567');
  });
}
