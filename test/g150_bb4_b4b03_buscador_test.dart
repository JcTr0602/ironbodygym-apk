/// 1.50 (B4b-03) — test de criterio: el buscador de
/// Pagaron reserva su hueco de 52 dp también cargando y
/// el campo real nace con radio 20 y alto 52.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pagaron_mes: hueco reservado y radio 20', () {
    final s = File('lib/ui/pagaron_mes.dart').readAsStringSync();
    expect(s.contains("ValueKey('pagaron-buscador-hueco')"), isTrue);
    expect(s.contains('Radius.circular(20)'), isTrue);
    expect(s.contains('height: 52'), isTrue);
  });
}
