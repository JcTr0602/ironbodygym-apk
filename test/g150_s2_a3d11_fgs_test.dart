// 1.50 (A3d-11): el tope de ticks sin correr del servicio
// de primer plano cubre CUALQUIER motivo de no-corrió
// (no solo sinSesion): un candado ajeno persistente ya
// no deja el servicio girando para siempre.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A3d-11 · el contador sin-correr es único por motivo', () {
    final src = File('lib/fotos_foreground.dart').readAsStringSync();
    expect(src.contains('_ticksSinCorrer++'), isTrue);
    expect(src.contains('_ticksSinSesion'), isFalse,
        reason: 'el contador exclusivo de sinSesion ya no existe');
    // El tope comparado es el del cortacircuitos.
    expect(
        src.contains(
            '_ticksSinCorrer >= _maxTicksSinProgreso'),
        isTrue);
  });
}
