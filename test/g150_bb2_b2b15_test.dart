// 1.50 B2b-15: acceso — cero filas en cero y botón de
// salida fuera de la tarjeta de datos.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha_acceso.dart').readAsStringSync();

  test('PIN y sesión solo se pintan afirmativos', () {
    expect(s, contains("if (a['debe_cambiar_pin'] == true)"));
    expect(s, contains("if (a['forzar_cambio_pin'] == true)"));
    expect(s, contains("if (a['tiene_sesion'] == true)"));
    expect(s, isNot(contains("a['debe_cambiar_pin'] == true ? 'Sí' : 'No'")));
    expect(s, isNot(contains("a['tiene_sesion'] != true")));
  });

  test('el botón de salida va tras cerrar la Tarjeta de datos', () {
    final iDatos = s.indexOf('Widget _seccionDatos()');
    final iBoton = s.indexOf('Volver a la ficha del cliente', iDatos);
    final tramo = s.substring(iDatos, iBoton);
    // La Tarjeta se cierra antes de que aparezca el botón.
    expect(tramo.lastIndexOf('Tarjeta('),
        lessThan(tramo.lastIndexOf('OutlinedButton.icon(')));
    expect(s, contains('el botón de salida vive FUERA de la'));
  });
}
