/// 1.50 (B4c-01) — test de criterio: la Cola enseña esqueleto
/// hasta resolver la primera carga (la bandera se lee en el
/// build) y el héroe sin verificar ya no manda a una tarjeta
/// de fotos que puede no estar.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cola: skeleton inicial + héroe sin puntero a tarjeta ausente', () {
    final s = File('lib/ui/cola.dart').readAsStringSync();
    expect(s.contains("ValueKey('cola-skeleton-inicial')"), isTrue);
    expect(s.contains('if (!_primeraCargaResuelta)'), isTrue);
    expect(s.contains('toca la tarjeta de fotos'), isFalse);
  });
}
