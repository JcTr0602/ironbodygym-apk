/// F2S-02 (1.48): contraste MEDIDO de los pares que la
/// pieza corrige — parejas on* del esquema, pares claros
/// de tintes de módulo y de WhatsApp, y los pares oscuros
/// de la familia casa* de F2S-01.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

double _ratio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('F2S-02: onTertiary/onError del esquema dan ≥4,5:1', () {
    for (final b in Brightness.values) {
      final e = esquemaIron(b, tactico: true);
      expect(_ratio(e.onTertiary, e.tertiary), greaterThanOrEqualTo(4.5),
          reason: 'onTertiary en $b');
      expect(_ratio(e.onError, e.error), greaterThanOrEqualTo(4.5),
          reason: 'onError en $b');
    }
  });

  test('F2S-02: el contenedor primario táctico sigue al cobalto', () {
    final e = esquemaIron(Brightness.light, tactico: true);
    expect(_ratio(e.onPrimaryContainer, e.primaryContainer),
        greaterThanOrEqualTo(4.5));
  });

  test('F2S-02: pares claros de módulo y WhatsApp ≥3:1 sobre blanco', () {
    for (final c in [
      AppColores.moduloCajaClaro,
      AppColores.moduloClientesClaro,
      AppColores.moduloEquipoClaro,
      AppColores.moduloSuplementosClaro,
      AppColores.moduloConfiguracionClaro,
      AppColores.moduloControlClaro,
      AppColores.whatsappClaro,
    ]) {
      expect(_ratio(c, Colors.white), greaterThanOrEqualTo(3.0),
          reason: '$c');
    }
  });

  test('F2S-01/02: par oscuro casa* legible sobre su fondo', () {
    expect(
        _ratio(AppColores.casaTextoOscuro, AppColores.casaFondoOscuro),
        greaterThanOrEqualTo(4.5));
    expect(
        _ratio(AppColores.casaIconoOscuro, AppColores.casaFondoOscuro),
        greaterThanOrEqualTo(3.0));
  });
}
