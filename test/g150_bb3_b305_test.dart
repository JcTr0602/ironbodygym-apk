// 1.50 B3-05: la fila de Pago de una Cuenta a la Casa
// enseña el chip «Casa · no paga» en vez del botón Pagar.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el trailing de la fila distingue Casa de cobrable', () {
    final s = File('lib/ui/pago.dart').readAsStringSync();
    expect(s, contains('trailing: esCuentaCasa(c)'));
    expect(s, contains("'Casa · no paga'"));
    // El botón Pagar sigue existiendo para los demás.
    expect(s, contains("texto: 'Pagar',"));
  });
}
