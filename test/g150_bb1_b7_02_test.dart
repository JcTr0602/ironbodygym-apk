// 1.50 B7-02: un fallo = una tarjeta en el Centro.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Avisos omite el primero y la sección exige más de uno', () {
    final s = File('lib/ui/centro_sync.dart').readAsStringSync();
    expect(s, contains('..._avisos.skip(1).map((a)'));
    expect(s, contains('if (_avisos.length > 1)'));
    // La advertencia de lecturas fallidas va ANTES del botón.
    final iAviso = s.indexOf('_avisoLecturasFallidas(),');
    final iBoton = s.indexOf('BotonPrimario(');
    expect(iAviso, greaterThan(0));
    expect(iBoton, greaterThan(iAviso));
  });
}
