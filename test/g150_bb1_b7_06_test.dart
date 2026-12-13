// 1.50 B7-06: el fallo se nombra por fuente en Centro y Detalle.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cada catch del Centro registra su fuente y se pinta', () {
    final s = File('lib/ui/centro_sync.dart').readAsStringSync();
    for (final nombre in [
      'el historial de corridas',
      'los conteos del teléfono',
      'los totales del servidor',
      'los avisos',
    ]) {
      expect(s, contains("fuentesFallidas.add('$nombre')"));
    }
    expect(s, contains('_fuentesFallidas.join'));
    expect(s, contains('List<String> _fuentesFallidas'));
  });

  test('el Detalle nombra tablas u operaciones', () {
    final s = File('lib/ui/centro_sync.dart').readAsStringSync();
    expect(s, contains('_falloTablas'));
    expect(s, contains('_falloOps'));
    expect(s, contains("'el desglose por tabla'"));
    expect(s, contains("'las operaciones subidas'"));
  });
}
