/// 1.50 (B5a-01) — UNA sola escalera de superficies por tema:
/// los helpers superficieElevada/Hundida honran la rama
/// táctica (antes devolvían la escalera neutra ignorándola)
/// y surfaceDim/surfaceBright del esquema también; la
/// hundida oscura neutra deja de ser MÁS CLARA que el fondo
/// táctico y de IGUALAR al fondo neutro (no se hundía).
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
  test('tokens: la hundida táctica oscura se hunde bajo la pizarra', () {
    expect(
        AppColores.superficieHundidaTacticaOscuro
            .computeLuminance(),
        lessThan(AppColores.pizarra.computeLuminance()));
    expect(AppColores.superficieElevadaTacticaOscuro,
        AppColores.acero);
    expect(AppColores.superficieHundidaOscuro.computeLuminance(),
        lessThan(AppColores.fondoOscuro.computeLuminance()));
  });

  testWidgets('helpers en táctico oscuro: escalera táctica', (t) async {
    final ctx = await _ctx(t, AppTema.tacticoOscuro());
    expect(AppColores.superficieElevada(ctx),
        AppColores.superficieElevadaTacticaOscuro);
    expect(AppColores.superficieHundida(ctx),
        AppColores.superficieHundidaTacticaOscuro);
  });

  testWidgets('helpers en Modo Sol: escalera táctica clara', (t) async {
    final ctx = await _ctx(t, AppTema.sol());
    expect(AppColores.superficieElevada(ctx),
        AppColores.superficieElevadaTacticaClaro);
    expect(AppColores.superficieHundida(ctx),
        AppColores.superficieHundidaTacticaClaro);
  });

  test('esquema táctico: surfaceDim/Bright de la escalera táctica', () {
    final oscuro = esquemaIron(Brightness.dark, tactico: true);
    expect(oscuro.surfaceDim, AppColores.pizarra);
    expect(oscuro.surfaceBright, AppColores.acero);
    final claro = esquemaIron(Brightness.light, tactico: true);
    expect(claro.surfaceDim, AppColores.papelFrio);
    // La rama neutra no se mueve.
    final neutro = esquemaIron(Brightness.dark);
    expect(neutro.surfaceDim, AppColores.fondoOscuro);
    expect(neutro.surfaceBright, AppColores.superficieElevadaOscuro);
  });
}
