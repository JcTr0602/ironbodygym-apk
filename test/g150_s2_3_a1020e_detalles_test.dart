// 1.50 S2-3 (A10-20·e): detallesDeOp es fail-closed —
// si la búsqueda del cliente falla, solo se muestra
// tipo, estado, fecha y el error, sin campos del payload.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/cola.dart';

void main() {
  test('detallesOpSinPayload no filtra el payload', () {
    final out = detallesOpSinPayload({
      'tipo': 'pago_mensual',
      'estado': 'error',
      'creado_en': '2026-12-13T08:00:00',
      'payload': '{"monto": 4000, "nombre": "Secreto"}',
    });
    expect(out.join(' '), contains('Tipo: pago_mensual'));
    expect(out.join(' '), contains('Estado: error'));
    expect(out.join(' '), isNot(contains('4000')));
    expect(out.join(' '), isNot(contains('Secreto')));
  });
}
