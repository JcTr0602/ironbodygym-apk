// 1.50 S2-3 (A10-06·m): valesVisiblesPorAprobar con
// single-flight compartido y memo por versión de lista;
// el aviso externo invalida la memo (actualización
// inmediata, sin TTL ni debounce).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-06·m · single-flight y memo por versión', () {
    final src = File('lib/ui/panel_premios.dart').readAsStringSync();
    expect(src.contains('_valesVuelo'), isTrue);
    expect(src.contains('if (vuelo != null) return vuelo;'), isTrue);
    expect(src.contains('_valesMemoVersion == version'), isTrue);
    expect(src.contains('_versionListaVales()'), isTrue);
    // Sin TTL/debounce: ningún Timer en el mecanismo.
    final i = src.indexOf('_versionListaVales()');
    final tramo = src.substring(i, i + 2600);
    expect(tramo.contains('Timer('), isFalse);
  });
}
