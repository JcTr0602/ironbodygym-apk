/// 1.50 (B5a-06) — campo y tarjeta ya no comparten
/// superficie en el tema: el relleno del campo es la
/// superficie HUNDIDA de su escalera (la misma raíz que
/// B5b-15 ataca en la primitiva _decoracionCampo).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('táctico oscuro: campo hundido, tarjeta grafito', () {
    final tema = AppTema.tacticoOscuro();
    expect(tema.inputDecorationTheme.fillColor,
        AppColores.superficieHundidaTacticaOscuro);
    expect(tema.cardTheme.color, AppColores.grafitoTactico);
    expect(tema.inputDecorationTheme.fillColor,
        isNot(tema.cardTheme.color));
  });

  test('Modo Sol: campo gris técnico, tarjeta blanca', () {
    final tema = AppTema.sol();
    expect(tema.inputDecorationTheme.fillColor,
        AppColores.superficieHundidaTacticaClaro);
    expect(tema.cardTheme.color, Colors.white);
  });

  test('alto contraste: el campo sigue plano con la superficie', () {
    final tema = AppTema.oscuroAltoContraste();
    expect(tema.inputDecorationTheme.fillColor, Colors.black);
  });
}
