// 1.50 S2-3 (A10-07·e): la Cola llama explícitamente a
// evaluarVigilanciaSync() durante su carga y el campo
// _avisosCentro (escrito, nunca leído) desaparece.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-07·e · llamada explícita sin campo no leído', () {
    final src = File('lib/ui/cola.dart').readAsStringSync();
    expect(src.contains('_avisosCentro'), isFalse);
    expect(src.contains('_evaluarVigilanciaAlCargar()'), isTrue);
    expect(src.contains('await evaluarVigilanciaSync();'), isTrue);
  });
}
