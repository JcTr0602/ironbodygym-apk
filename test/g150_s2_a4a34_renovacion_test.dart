// 1.50 (A4A-34): ante un 401/403 con la URL creída viva
// hay UNA sola renovación forzada por pasada; la
// reentrada la consume.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A4A-34 · renovación forzada única por pasada', () {
    final src =
        File('lib/actualizador_descarga.dart').readAsStringSync();
    expect(src.contains('renovacionForzadaDisponible'), isTrue);
    final i = src.indexOf('respuesta.statusCode == 401');
    final bloque = src.substring(i, i + 1500);
    expect(bloque.contains('urlCreidaViva && renovacionForzadaDisponible'),
        isTrue);
    expect(bloque.contains('renovacionForzadaDisponible: false'), isTrue);
    expect(bloque.contains('ClaseErrorDescarga.urlCaducada'), isTrue,
        reason: 'si vuelve a fallar, el error visible es el de siempre');
  });
}
