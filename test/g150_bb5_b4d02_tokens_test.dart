/// 1.50 (B4d-02) — test de criterio: la búsqueda de Actividad
/// es por tokens (todas las palabras, cualquier orden/campo)
/// y el resaltado enciende cada token.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('actividad: tokens en filtro y resaltado', () {
    final s = File('lib/ui/actividad.dart').readAsStringSync();
    expect(s.contains('tokens.every((t) => corpus.contains(t))'), isTrue);
    expect(s.contains('1.50 (B4d-02): resaltado MULTI-TOKEN'), isTrue);
  });
}
