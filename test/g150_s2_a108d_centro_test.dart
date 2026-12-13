// 1.50 (A1-08·d): una sola advertencia de lecturas
// parciales (arriba) y un único «Reintentar» de lecturas
// en la sección de atención del Centro de sync.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A1-08·d · sin tarjeta duplicada de lecturas fallidas', () {
    final src = File('lib/ui/centro_sync.dart').readAsStringSync();
    // El texto largo de la fuente solo aparece en la
    // advertencia única (ya no en la sección de atención).
    expect('el diario de sincronización de '.allMatches(src).length,
        lessThanOrEqualTo(1));
    expect(src.contains('Lecturas parciales en el diario de '), isTrue);
  });
}
