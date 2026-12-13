// 1.50 (A1-16·b): el drenado de refrescos sin escritura
// no cuenta como intento los ciclos bloqueados por una
// op local no terminal, y tiene presupuesto total.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A1-16·b · bloqueo por op local no quema intentos + presupuesto', () {
    final src = File('lib/sync.dart').readAsStringSync();
    final i = src.indexOf('_refrescarClientesSinEscrituraPendientes() async');
    final bloque = src.substring(i, i + 6500);
    expect(bloque.contains('bloqueadoPorOpLocal'), isTrue);
    expect(bloque.contains('presupuestoDrenado'), isTrue);
    // La rama de bloqueo va ANTES de la caducidad F1C-21.
    expect(
        bloque.indexOf('else if (bloqueadoPorOpLocal)'),
        lessThan(bloque.indexOf('intentos >= 30')));
  });
}
