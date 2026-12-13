// 1.50 B7-11: la línea de corrida en curso distingue
// espera, error y «sin corrida».
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el FutureBuilder nombra espera y error', () {
    final s = File('lib/ui/centro_sync.dart').readAsStringSync();
    expect(s, contains('ConnectionState.waiting'));
    expect(s, contains("'Leyendo la corrida en curso…'"));
    expect(s, contains('s2.hasError'));
    expect(s, contains("'No se pudo leer la corrida en curso.'"));
  });
}
