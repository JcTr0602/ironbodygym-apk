/// 1.50 (B5a-05) — UN solo lenguaje de borde: el marco de
/// tarjeta (bordeTarjeta) es el que usan el cardTheme en
/// AMBOS temas, el helper AppElevacion.borde y los modales
/// (diálogo y hoja llevan side). Sustituye a los cuatro
/// lenguajes que convivían (luzBarra 24 %, bordeTarjeta
/// 25 %, borde genérico y sobreMarca 1,5 px en Sol).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

Future<BuildContext> _ctx(WidgetTester tester, ThemeData tema) async {
  late BuildContext ctx;
  await tester.pumpWidget(MaterialApp(
    theme: tema,
    home: Builder(builder: (c) {
      ctx = c;
      return const SizedBox.shrink();
    }),
  ));
  return ctx;
}

void main() {
  test('cardTheme: el lado es bordeTarjeta en oscuro y en Sol', () {
    final oscuro = AppTema.tacticoOscuro().cardTheme.shape
        as RoundedRectangleBorder;
    expect(oscuro.side.color, AppColores.bordeTarjetaOscuro);
    expect(oscuro.side.width, 1);
    final sol = AppTema.sol().cardTheme.shape as RoundedRectangleBorder;
    expect(sol.side.color, AppColores.bordeTarjetaClaro);
    expect(sol.side.width, 1);
  });

  testWidgets('AppElevacion.borde en oscuro: bordeTarjeta', (t) async {
    final oscuro = await _ctx(t, AppTema.tacticoOscuro());
    expect(AppElevacion.borde(oscuro, 1).top.color,
        AppColores.bordeTarjetaOscuro);
    // El nivel 0 sigue plano, sin borde (lado none: ancho 0).
    expect(AppElevacion.borde(oscuro, 0).top.width, 0);
  });

  testWidgets('AppElevacion.borde en Sol: bordeTarjeta', (t) async {
    final sol = await _ctx(t, AppTema.sol());
    expect(AppElevacion.borde(sol, 1).top.color,
        AppColores.bordeTarjetaClaro);
  });

  test('modales con side: diálogo y hoja', () {
    final tema = AppTema.tacticoOscuro();
    final dialogo = tema.dialogTheme.shape as RoundedRectangleBorder;
    expect(dialogo.side.color, AppColores.bordeOscuro);
    final hoja =
        tema.bottomSheetTheme.shape as RoundedRectangleBorder;
    expect(hoja.side.color, AppColores.bordeOscuro);
  });
}
