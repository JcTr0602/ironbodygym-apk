// 1.50 S2-4 (A10-24·k): el borrador de Guía corrupto se muestra
// dañado/no disponible, nunca «sin título», y no se borra solo.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/guia_lista.dart';

void main() {
  test('A10-24·k · marca de dañado y decisión explícita', () {
    expect(docBorradorDanado({kDocBorradorDanado: true}), isTrue);
    expect(docBorradorDanado({'titulo': 'Pecho'}), isFalse);
    expect(docBorradorDanado({}), isFalse);
    final src = File('lib/ui/guia_lista.dart').readAsStringSync();
    expect(src.contains('Borrador dañado — no disponible'), isTrue);
    expect(src.contains('_mostrarBorradorDanado'), isTrue);
    expect(src.contains('guiaEliminarBorrador'), isTrue);
  });
}
