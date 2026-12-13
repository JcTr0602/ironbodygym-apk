// 1.50 (A4A-29): _parcheIntegro comprueba la huella
// (SHA-256 persistido), no solo existencia y tamaño.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A4A-29 · _parcheIntegro pasa el SHA del estado', () {
    final src =
        File('lib/actualizador_controlador.dart').readAsStringSync();
    final i = src.indexOf('Future<bool> _parcheIntegro(');
    final bloque = src.substring(i, i + 400);
    expect(bloque.contains('estado.parcheSha256'), isTrue);
    expect(bloque.contains(', null)'), isFalse,
        reason: 'ya no se verifica sin huella');
  });
}
