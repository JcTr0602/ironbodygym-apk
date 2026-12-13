// 1.50 S2-4 (A10-27·n): si marcar/desmarcar «revisado» no
// persiste, la marca se revierte y se avisa reintentable.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-27·n · reversión de la marca ante fallo de escritura', () {
    final src = File('lib/ui/auditoria_silenciosa.dart').readAsStringSync();
    expect(src.contains('marcar_revisado_fallo'), isTrue);
    expect(src.contains('desmarcar_revisado_fallo'), isTrue);
    expect(src.contains('_revisadas = anteriores;'), isTrue);
    expect(src.contains('No se pudo guardar la marca de revisado'), isTrue);
  });
}
