/// P-GES-95 (Gestión 1.48, B06-P26): los colores de TEXTO de
/// chip de `AppColores.chipTexto` cumplen contraste >= 3.0
/// (umbral de texto grande/UI de la casa) sobre el fondo de
/// superficie de cada tema — en claro sobre blanco y en
/// oscuro sobre el carbón de superficie. Si un token cambia
/// y se queda corto, este test lo caza antes que el campo.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

double _luminancia(Color c) {
  double lin(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

double _contraste(Color a, Color b) {
  final la = _luminancia(a);
  final lb = _luminancia(b);
  final mayor = la > lb ? la : lb;
  final menor = la > lb ? lb : la;
  return (mayor + 0.05) / (menor + 0.05);
}

void main() {
  const nombres = <int, String>{
    0: 'éxito',
    1: 'info',
    2: 'alerta',
    3: 'error',
    4: 'neutral',
    5: 'agotado',
  };

  test('chipTexto claro: contraste >= 3.0 sobre blanco', () {
    for (final e in nombres.entries) {
      final ratio =
          _contraste(AppColores.chipTexto(e.key, false), Colors.white);
      expect(ratio, greaterThanOrEqualTo(3.0),
          reason: 'chip ${e.value} en claro: $ratio');
    }
  });

  test('chipTexto oscuro: contraste >= 3.0 sobre la superficie oscura', () {
    for (final e in nombres.entries) {
      final ratio = _contraste(
          AppColores.chipTexto(e.key, true), AppColores.superficieOscuro);
      expect(ratio, greaterThanOrEqualTo(3.0),
          reason: 'chip ${e.value} en oscuro: $ratio');
    }
  });
}
