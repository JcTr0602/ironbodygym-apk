// 1.50 B2b-16: «Cambiar teléfono» en el Wrap principal y
// el progreso de _ocupado bajo el título «Acciones».
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha_acceso.dart').readAsStringSync();

  test('Cambiar teléfono vive en el Wrap principal, no en ocasionales', () {
    final iTel = s.indexOf('final Widget? botonTelefono');
    final iWrap = s.indexOf('if (botonTelefono != null) botonTelefono');
    final iOcasionales = s.indexOf('final ocasionales');
    expect(iTel, greaterThan(0));
    expect(iWrap, greaterThan(iTel));
    // Una sola definición del botón en todo el archivo.
    expect('Cambiar teléfono'.allMatches(s).length, 2); // botón + comentario
    expect(iOcasionales, greaterThan(0));
  });

  test('el progreso va bajo el título y no al pie de la tarjeta', () {
    final iAcciones = s.indexOf("const Text('Acciones'");
    final iProgreso = s.indexOf('LinearProgressIndicator()', iAcciones);
    final iZona = s.indexOf('Zona delicada', iAcciones);
    expect(iProgreso, greaterThan(iAcciones));
    expect(iProgreso, lessThan(iZona));
    expect('LinearProgressIndicator()'.allMatches(s).length, 1);
  });
}
