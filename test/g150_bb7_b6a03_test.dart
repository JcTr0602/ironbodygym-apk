/// 1.50 (B6a-03, MATIZADA) — el subtítulo de la fila
/// completa de SyncBanner admite 2 líneas; la tira de
/// error se queda a 1 (presupuesto G10 deliberado).
/// Lectura de fuente, como el precedente de B5b-14: el
/// banner depende del motor de sync y su subtítulo no
/// se fuerza en un pump sin motor.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('B6a-03: subtítulo de fila completa a 2 líneas', () {
    final s = File('lib/ui/widgets.dart').readAsStringSync();
    final i = s.indexOf('AnimatedSwitcher(');
    final seg = s.substring(i, i + 900);
    expect(seg, contains('maxLines: 2'));
    expect(seg, contains('B6a-03'));
  });
}
