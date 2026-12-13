/// 1.50 (B5a-03, MATIZADA) — solo el matiz confirmado:
/// el radio-20 de tarjeta NO existía en la escala; nace
/// como token y lo consumen el cardTheme (ambos temas de
/// producción) y la primitiva Tarjeta. La parte
/// «elevation: 0 en todo» NO se construye: la sombra de
/// tarjeta es diseño deliberado (1.29 D-18) y quitarla es
/// veredicto visual de Jc (propuesta asentada en el informe).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('AppRadio.tarjeta = 20 y la escala previa intacta', () {
    expect(AppRadio.tarjeta, 20.0);
    expect(AppRadio.lg, 16.0);
  });

  test('cardTheme de producción: radio de tarjeta único (20)', () {
    for (final tema in [AppTema.tacticoOscuro(), AppTema.sol()]) {
      final forma = tema.cardTheme.shape as RoundedRectangleBorder;
      expect(forma.borderRadius, BorderRadius.circular(AppRadio.tarjeta));
    }
  });

  test('la primitiva Tarjeta pinta con el radio de tarjeta', () {
    final s = File('lib/ui/componentes.dart').readAsStringSync();
    expect(s.contains('BorderRadius.circular(AppRadio.tarjeta)'), isTrue);
  });

  test('la sombra deliberada NO se retira (propuesta a Jc)', () {
    // El cardTheme conserva su elevation de la casa.
    expect(AppTema.tacticoOscuro().cardTheme.elevation, 2);
  });
}
