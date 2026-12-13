// 1.50 B7-03: el error del Detalle va tras la cabecera;
// el desglose bueno se conserva (A1-14·d).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('error antes que «Por tabla» y single-flight presente', () {
    final s = File('lib/ui/centro_sync.dart').readAsStringSync();
    final iErr = s.indexOf('No se pudo leer el desglose');
    final iTabla = s.indexOf("const Text('Por tabla'");
    expect(iErr, greaterThan(0));
    expect(iTabla, greaterThan(iErr));
    expect(s, contains('_cargaEnVueloDetalle'));
    expect(s, contains('var tablas = _tablas;'));
    expect(s, contains('1.50 (B7-03)'));
  });
}
