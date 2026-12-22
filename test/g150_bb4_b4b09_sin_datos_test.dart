/// 1.50 (B4b-09, MATIZADA) — test de criterio: la fila
/// marcadora «sin datos» existe solo en la vía del dueño
/// (la carga la crea con AuthService().isOwner) y la nota
/// de reconciliación cuenta desde _ocultosNota.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pagaron_mes: marcadora solo-dueño y _ocultosNota', () {
    final s = File('lib/ui/pagaron_mes.dart').readAsStringSync();
    expect(s.contains("'sin_datos': true"), isTrue);
    expect(s.contains('AuthService().isOwner'), isTrue);
    expect(s.contains('Pago registrado · datos aún'), isTrue);
    expect(s.contains('_ocultosNota = ids.length - lista.length'), isTrue);
  });
}
