// 1.50 A8b-24: fila ausente en el espejo bloquea el reverso.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el guardarraíl del reverso trata la ausencia como bloqueo', () {
    final s = File('lib/ui/servicios_detalle.dart').readAsStringSync();
    expect(s, contains('reverso_sin_pomo_espejo'));
    expect(s, contains('reverso_sin_lote_espejo'));
    expect(s, contains('aún no bajó a este teléfono'));
    // La ausencia ya no cae al camino de «sin guardarraíl»:
    // ambos guardarraíles devuelven false ante lista vacía.
    final i = s.indexOf('reverso_sin_pomo_espejo');
    expect(s.substring(i, i + 400), contains('return false'));
  });
}
