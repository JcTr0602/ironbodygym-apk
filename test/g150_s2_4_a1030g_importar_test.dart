// 1.50 S2-4 (A10-30·g): si el candado o la limpieza de sellos
// fallan al importar, se registra, se muestra y se reintenta;
// la base no se da por sincronizada.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-30·g · vía compartida con error registrado y puerta al éxito',
      () {
    final src = File('lib/ui/ajustes.dart').readAsStringSync();
    expect(src.contains('_aplicarCandadoYLimpiezaSellos'), isTrue);
    expect(src.contains('importar_candado_fallo'), isTrue);
    expect(src.contains('importar_limpieza_sellos_fallo'), isTrue);
    expect(src.contains('Un paso de la importación falló'), isTrue);
    // Ya no quedan los catch silenciosos de esos dos pasos.
    expect(src.contains("setMeta(kMetaCandadoTrasImportar, '1');\n        unawaited"),
        isFalse);
  });
}
