/// 1.39 (Hydrogen H-05, adjudicado CONFIRMADO, solo
/// demo): la vista «Día en cero» del demo enseñaba el
/// TuMesDemo con las cifras fijas del mes cargado
/// (84 · 12.600) — un mes lleno dentro del estado cero —
/// y su tarjeta «Mostrador al día» era pulsable a
/// _sinDestino, pareciendo una puerta cuando en la app
/// real no lleva toque.
///
/// La corrección: fuera el TuMesDemo de la vista cero
/// (con el mes en cero la Zona 3 no existe, DES-PR-05)
/// y la tarjeta «Mostrador al día» sin onTap.
///
/// Verificación: contratos de fuente sobre la vista
/// _duenoCero del demo.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final demo =
      File('lib/main_demo_principal_nueva.dart').readAsStringSync();
  final ini = demo.indexOf('List<Widget> _duenoCero(');
  final fin = demo.indexOf('List<Widget> _cuerpoEntrenador(', ini);
  final cero = demo.substring(ini, fin);

  group('H-05: el día en cero del demo es honesto', () {
    test('sin TuMesDemo de cifras fijas', () {
      expect(cero, isNot(contains('TuMesDemo(')));
      expect(cero, isNot(contains('3 · TU MES')));
    });

    test('la tarjeta «Mostrador al día» no es pulsable',
        () {
      expect(cero, contains("Text('Mostrador al día'"));
      final t = cero.indexOf('_TarjetaDemo(');
      final tarjeta = cero.substring(t, t + 120);
      expect(tarjeta, isNot(contains('onTap')));
    });

    test('la vista cargada sí conserva su TuMesDemo',
        () {
      final ini2 = demo.indexOf('List<Widget> _cuerpoDueno(');
      final cargado = demo.substring(ini2, ini);
      expect(cargado, contains('TuMesDemo(onTap: _sinDestino)'));
    });
  });
}
