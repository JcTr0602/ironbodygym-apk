// 1.50 (A4A-04): el evento `ofrecida` de telemetría se
// desduplica por release con un marcador mínimo
// independiente; deOferta sigue sin persistirse.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A4A-04 · marcador de ofrecida y limpieza', () {
    final src =
        File('lib/actualizador_controlador.dart').readAsStringSync();
    expect(src.contains('_ofrecidaYaRegistrada'), isTrue);
    expect(src.contains('_limpiarOfrecidaRegistrada'), isTrue);
    final i = src.indexOf('if (estado == null) {');
    final bloque = src.substring(i, i + 900);
    expect(bloque.contains('_ofrecidaYaRegistrada(oferta.releaseId)'),
        isTrue);
    // deOferta se devuelve sin guardarEstado en esa rama.
    expect(bloque.contains('guardarEstado'), isFalse);
  });
}
