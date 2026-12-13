// 1.50 B7-01: sin foto buena, la pantalla lo dice; la hora
// de la foto solo avanza con una carga completa (A1-13·d).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la hora solo avanza sin lecturas fallidas y el nulo se nombra', () {
    final s = File('lib/ui/centro_sync.dart').readAsStringSync();
    expect(s, contains('if (fallidas == 0) _horaFoto = ahoraHabana();'));
    expect(s, contains('Todavía no hay una foto'));
    expect(s, contains('buena: la primera lectura falló.'));
    // La frase de la foto conservada solo se pinta con hora real.
    expect(s, contains("_horaFoto == null ? ' Todavía no hay una foto "));
  });
}
