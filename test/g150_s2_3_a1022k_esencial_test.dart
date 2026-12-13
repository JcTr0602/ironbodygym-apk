// 1.50 S2-3 (A10-22·k): fuente única del flag esencial —
// la función compartida esEsencial; la copia local
// _esEsencial ya no existe.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/guia_lista.dart';

void main() {
  test('flagEsencialGuia: el flag persistido manda', () {
    expect(flagEsencialGuia(true), isTrue);
    expect(flagEsencialGuia(1), isTrue);
    expect(flagEsencialGuia(false), isFalse);
    expect(flagEsencialGuia(0), isFalse);
    expect(flagEsencialGuia(null), isFalse);
  });

  test('A10-22·k · sin copia local', () {
    final src = File('lib/ui/guia_lista.dart').readAsStringSync();
    expect(src.contains('bool _esEsencial'), isFalse);
  });
}
