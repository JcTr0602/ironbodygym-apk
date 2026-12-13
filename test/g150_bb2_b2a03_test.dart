// 1.50 B2a-03: vencido + transferencia por conciliar ya
// no pierde «Renovar»: segunda fila Conciliar+Renovar.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la rama conciliar tiene segunda fila con Renovar si vencido', () {
    final s = File('lib/ui/ficha.dart').readAsStringSync();
    final iBarra = s.indexOf('bottomNavigationBar');
    final i = s.indexOf("'conciliar')", iBarra);
    final tramo = s.substring(i, s.indexOf('                          else', i));
    expect(tramo, contains("texto: 'Conciliar',"));
    expect(tramo, contains('if (vencido) ...['));
    expect(tramo, contains("texto: 'Renovar',"));
    // «Cobrar» aparece una sola vez en la rama (primera fila).
    expect("texto: 'Cobrar',".allMatches(tramo).length, 1);
  });
}
