// 1.50 A7e-09 (CONSERVAR): chipTexto por índice + assert.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
void main() {
  test('chipTexto responde en todo el rango 0..5', () {
    for (var i = 0; i <= 5; i++) {
      expect(AppColores.chipTexto(i, true), isNotNull);
      expect(AppColores.chipTexto(i, false), isNotNull);
    }
  });
}
