// 1.49 DIN2-4-03 (a) / DIN2-4-05 (b): huella de duplicado de la
// venta de suplemento — suplemento + cantidad + precio + cliente
// + método + fiado.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/aviso_duplicado.dart';

void main() {
  Map<String, dynamic> payload({
    int? clienteId = 7,
    String? metodo = 'efectivo',
    bool fiado = false,
  }) =>
      {
        'suplemento_id': 3,
        'cantidad': 2,
        'precio_venta_centavos': 150000,
        if (clienteId != null) 'cliente_id': clienteId,
        if (metodo != null) 'metodo_pago': metodo,
        if (fiado) 'es_fiado': 1,
      };

  bool coincide(Map<String, dynamic> p,
          {int? clienteId = 7,
          String? metodo = 'efectivo',
          bool fiado = false}) =>
      huellaVentaSuplementoCoincide(p,
          suplementoId: 3,
          cantidad: 2,
          precioVentaCentavos: 150000,
          clienteId: clienteId,
          metodoPago: metodo,
          esFiado: fiado);

  test('venta idéntica completa coincide', () {
    expect(coincide(payload()), isTrue);
  });

  test('mismo importe a otro cliente NO coincide', () {
    expect(coincide(payload(), clienteId: 9), isFalse);
    expect(coincide(payload(clienteId: 9)), isFalse);
  });

  test('mismo importe con otro método NO coincide', () {
    expect(coincide(payload(metodo: 'transferencia')), isFalse);
  });

  test('fiado frente a pagada del mismo importe NO coincide', () {
    expect(
        coincide(payload(metodo: null, fiado: true),
            metodo: null, fiado: true),
        isTrue);
    expect(coincide(payload(metodo: null, fiado: true)), isFalse);
  });

  test('externo sin cliente coincide solo con externo', () {
    expect(coincide(payload(clienteId: null), clienteId: null), isTrue);
    expect(coincide(payload(clienteId: null)), isFalse);
  });
}
