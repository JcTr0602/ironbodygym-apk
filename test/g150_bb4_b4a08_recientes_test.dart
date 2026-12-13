/// 1.50 (B4a-08, MATIZADA) — test de criterio: los
/// recientes del Directorio se releen al volver a la app
/// y tras el gesto de actualizar (antes solo nacían en
/// initState y al volver de una ficha: su foto quedaba
/// estancada). La otra mitad de la pieza (pasar el panel
/// a franja horizontal estrecha) es cambio visual que
/// decide Jc: queda como PROPUESTA A JC, sin código.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('buscar.dart relee recientes en resumed y al actualizar', () {
    final s = File('lib/ui/buscar.dart').readAsStringSync();
    final resumed = s.substring(
        s.indexOf('didChangeAppLifecycleState'),
        s.indexOf('didChangeAppLifecycleState') + 700);
    expect(resumed.contains('_cargarRecientes()'), isTrue);
    final actualizar = s.substring(
        s.indexOf('Future<void> _actualizar()'),
        s.indexOf('Future<void> _actualizar()') + 500);
    expect(actualizar.contains('_cargarRecientes()'), isTrue);
  });
}
