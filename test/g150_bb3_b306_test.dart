// 1.50 B3-06 = MUERTA con evidencia: el riesgo que la
// pieza perseguía (cobrar la tarifa estándar habiendo una
// especial sin verificar, con el aviso muriendo en un
// snack) ya está cerrado en el código vivo por DIN2-5-04
// (1.49): sin lectura de tarifas verificada el cobro NO
// se abre (return null antes del Paso 1) — más fuerte que
// el aviso persistente que la nota proponía. Este test
// fija el criterio para que no se reabra en silencio.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('especial sin verificar bloquea el cobro antes del Paso 1', () {
    final s = File('lib/ui/dialogo_pago.dart').readAsStringSync();
    final i = s.indexOf('if (especialSinVerificar && context.mounted)');
    expect(i, greaterThan(0));
    final tramo = s.substring(i, s.indexOf('preciosMapa', i));
    expect(tramo, contains('no se cobra hasta verificarla'));
    expect(tramo, contains('return null;'));
    // Y el bloqueo va ANTES de abrir el Paso 1.
    expect(i, lessThan(s.indexOf('_DialogoPaso1Pago(')));
  });
}
