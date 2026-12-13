/// 1.50 (B4a-17, MATIZADA) — test de criterio F-COLOR:
/// en Buscar, el naranja ya no significa filtro activo ni
/// selección (van en info) y el «NUEVA» fijo del menú
/// rápido se retiró. La otra mitad de la pieza (alinear
/// el swipe de Listas a naranja) es la parte discutible
/// de la matización: NO se construye.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('buscar.dart: sin «NUEVA» fijo y filtro en info', () {
    final s = File('lib/ui/buscar.dart').readAsStringSync();
    expect(s.contains("Text('NUEVA'"), isFalse);
    expect(
        s.contains('BorderSide(color: AppColores.info)'), isTrue);
    expect(s.contains('AppColores.info.withValues(alpha: 0.12)'),
        isTrue);
  });
}
