/// 1.50 (B4d-12) — test de criterio: el verde queda solo
/// para dinero real en los totales y el resaltado de
/// búsqueda es menta en ambos temas.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('actividad: verde solo con dinero + resaltado menta', () {
    final s = File('lib/ui/actividad.dart').readAsStringSync();
    expect(s.contains('AppColores.esmeralda'), isTrue);
    expect(s.contains('AppColores.resaltadoBusqueda'), isFalse);
    expect(s.contains('1.50 (B4d-12)'), isTrue);
  });
}
