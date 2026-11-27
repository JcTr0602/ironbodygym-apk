/// 1.39 (Hydrogen H-08, adjudicado CONFIRMADO): la
/// tarjeta del entrenador tenía dos puertas de nómina
/// con el mismo permiso y pantallas casi homónimas: la
/// celda «Mi base del mes» abría NominaScreen (la del
/// dueño) y el botón «Mi nómina» abría MiNominaScreen
/// (la suya). El entrenador que tocaba la celda caía en
/// la pantalla equivocada.
///
/// La corrección: puerta única — la celda abre la misma
/// MiNominaScreen que el botón.
///
/// Verificación: contratos de fuente sobre la tarjeta
/// del entrenador.
///
/// Reconciliado en INT-E3 citando E3-G (dirección G-A):
/// la tarjeta financiera del entrenador se jubiló y su
/// superficie sucesora es la banda grafito _bandaTurno,
/// con la misma puerta única de nómina y la misma
/// compuerta M1-07. Los contratos se re-anclan sin
/// cambiar ninguna garantía.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final home = File('lib/ui/home.dart').readAsStringSync();
  final ini = home.indexOf('Widget _bandaTurno()');
  final fin = home.indexOf('final _clavePorDecidir', ini);
  final card = home.substring(ini, fin);

  group('H-08: una sola puerta de nómina', () {
    test('la celda y el botón abren MiNominaScreen', () {
      expect(
          'MiNominaScreen()'.allMatches(card).length, 2,
          reason: 'celda y botón, la misma pantalla');
    });

    test('la tarjeta del entrenador ya no abre la '
        'nómina del dueño', () {
      expect(card, isNot(contains('_ir(const NominaScreen())')));
    });

    test('la compuerta M1-07 se conserva', () {
      expect(card, contains('if (puedeNomina)'));
      expect(card, contains("'Mi base del mes (×\$_tarifaMes)'"));
      expect(card, contains("label: const Text('Mi nómina')"));
    });
  });
}
