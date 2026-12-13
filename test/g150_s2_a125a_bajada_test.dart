// 1.50 (A1-25·a): el mensaje de la bajada completa cita
// el conteo de ops tomado DENTRO del candado del pull.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A1-25·a · bajadaCompleta usa pendientesAlEntrar del pull', () {
    final src = File('lib/sync.dart').readAsStringSync();
    expect(src.contains('final int pendientesAlEntrar;'), isTrue);
    final i = src.indexOf('Future<BajadaCompletaResultado> bajadaCompleta');
    final bloque = src.substring(i, i + 2600);
    expect(
        bloque.contains(
            'res.corrio ? res.pendientesAlEntrar : pendientesAntes'),
        isTrue);
    expect(bloque.contains('pendientesAntes: pendientesParaMensaje'),
        isTrue);
  });
}
