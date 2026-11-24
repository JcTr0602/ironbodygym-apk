/// 1.39 (Hydrogen H-14, adjudicado CONFIRMADO):
/// _turnosPendientesCard pintaba una línea por turno sin
/// cerrar, sin tope ni resumen: la tarjeta del
/// entrenador crecía sin límite con los turnos
/// acumulados.
///
/// La corrección: tope de 3 líneas y una línea «… y N
/// más» con el resto (la cabecera ya lleva el conteo
/// total).
///
/// Verificación: contratos de fuente sobre la tarjeta.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final home = File('lib/ui/home.dart').readAsStringSync();
  final ini = home.indexOf('Widget _turnosPendientesCard()');
  final fin = home.indexOf('String _nombreTurno', ini);
  final card = home.substring(ini, fin);

  group('H-14: turnos sin cerrar con tope', () {
    test('solo se pintan las 3 primeras líneas', () {
      expect(card, contains('for (final t in pend.take(3))'));
      expect(card, isNot(contains('for (final t in pend)')));
    });

    test('el resto se resume en «… y N más»', () {
      expect(card, contains('if (pend.length > 3)'));
      expect(card, contains("'… y \${pend.length - 3} más'"));
    });
  });
}
