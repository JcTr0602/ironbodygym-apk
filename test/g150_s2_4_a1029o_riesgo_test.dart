// 1.50 S2-4 (A10-29·o): en Riesgo manda la última petición
// válida; las pasadas anteriores se descartan.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-29·o · token de última petición en riesgo.dart', () {
    final src = File('lib/ui/riesgo.dart').readAsStringSync();
    expect(src.contains('TokenRecarga'), isTrue);
    expect(src.contains('_cargarDatos(token)'), isTrue);
    expect(src.contains('_tokenCarga.esVigente(token)'), isTrue);
  });
}
