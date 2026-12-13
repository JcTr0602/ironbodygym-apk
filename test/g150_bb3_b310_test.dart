// 1.50 B3-10: en el Paso 1, el Resumen (con el monto en
// rango héroe displayPequeno) va antes de la tarjeta de
// datos para transferir y de la foto del comprobante.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el Resumen precede a la transferencia y el monto es héroe', () {
    final s = File('lib/ui/dialogo_pago.dart').readAsStringSync();
    final iResumen = s.indexOf("const Text('Resumen'");
    final iTarjeta = s.indexOf('TarjetaDatosTransferir(');
    expect(iResumen, greaterThan(0));
    expect(iResumen, lessThan(iTarjeta));
    final tramo = s.substring(iResumen, iTarjeta);
    expect(tramo, contains('AppTexto.displayPequeno'));
    expect(tramo, contains("'Monto: "));
  });
}
