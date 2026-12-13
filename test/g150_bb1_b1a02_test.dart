// 1.50 B1a-02: intercambio condicionado a urgencia real;
// en día limpio el orden de campo (dinero primero) no se toca.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/home.dart').readAsStringSync();

  test('la condición de intercambio exige urgencia, acción visible y dinero', () {
    expect(
        s,
        contains(
            'final intercambia = urgenciaReal && accionVisible && hayDinero;'));
    expect(s, contains('if (intercambia) slotAccion(),'));
    expect(s, contains('if (hayDinero) slotDinero(),'));
    expect(s, contains('if (!intercambia) slotAccion(),'));
  });

  test('la urgencia sale de la fórmula del titular sobre el estado vivo', () {
    expect(s, contains('bool get _hayUrgenciaRealMostrador'));
    expect(s, contains('urgenciaReal: _hayUrgenciaRealMostrador,'));
    expect(s, contains('g.porDecidir + g.vencenOAtrasados > 0'));
  });
}
