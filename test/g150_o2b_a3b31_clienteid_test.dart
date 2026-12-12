/// 1.50 (A3b-31): `registrarVentaSuplemento` solo exigía
/// clienteId != null (el 0/negativo encolaba una op
/// condenada) y `registrarMedicionCliente` ni eso. Ambos
/// exigen ahora un id real (> 0) en la frontera.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/mediciones_cliente.dart';
import 'package:ironbody_gym/negocio.dart';

void main() {
  test('venta de suplemento con clienteId 0 o negativo lanza '
      'antes de tocar la BD', () async {
    for (final id in [0, -3]) {
      await expectLater(
        registrarVentaSuplemento(
          suplementoId: 1,
          cantidad: 1,
          precioOficial: 100,
          precioVenta: 100,
          moneda: 'CUP',
          compradorTipo: 'cliente',
          clienteId: id,
          compradorNombre: 'X',
          metodoPago: 'efectivo',
        ),
        throwsA(isA<Exception>()),
      );
    }
  });

  test('registrarMedicionCliente con clienteId <= 0 lanza',
      () async {
    for (final id in [0, -1]) {
      await expectLater(
        registrarMedicionCliente(
            clienteId: id, medidas: {'peso_kg': 80}),
        throwsA(isA<Exception>()),
      );
    }
  });
}
