/// 1.50 (B5a-12, MATIZADA) — el resto confirmado:
/// doradoReal gana su resolver *De() (solo existía la
/// pareja de constantes), avisoPanelBorde gana su par
/// claro y su helper (la nota corrige la propuesta:
/// avisoPanelFondo SÍ tenía par; el que carecía de par y
/// de helper era solo el borde) y el pulgar del
/// interruptor seleccionado va en sobreMarca como la
/// marca de checkbox y de los pickers (antes blanco).
library;

import 'dart:io';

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
  testWidgets('doradoRealDe por brillo', (t) async {
    final oscuro = await _ctx(t, AppTema.tacticoOscuro());
    expect(AppColores.doradoRealDe(oscuro), AppColores.doradoReal);
  });

  testWidgets('avisoPanel: fondo y borde con helper', (t) async {
    final oscuro = await _ctx(t, AppTema.tacticoOscuro());
    expect(AppColores.avisoPanelFondoDe(oscuro),
        AppColores.avisoPanelFondoOscuro);
    expect(AppColores.avisoPanelBordeDe(oscuro),
        AppColores.avisoPanelBordeOscuro);
  });

  testWidgets('avisoPanel en claro: par claro del borde', (t) async {
    final claro = await _ctx(t, AppTema.sol());
    expect(AppColores.avisoPanelBordeDe(claro),
        AppColores.avisoPanelBordeClaro);
    expect(AppColores.doradoRealDe(claro),
        AppColores.doradoRealOscuro);
  });

  test('el panel de Admin consume los helpers, no el ternario', () {
    final s = File('lib/ui/admin.dart').readAsStringSync();
    expect(s.contains('AppColores.avisoPanelFondoDe(context)'), isTrue);
    expect(s.contains('AppColores.avisoPanelBordeDe(context)'), isTrue);
  });

  test('pulgar del interruptor seleccionado: sobreMarca', () {
    final tema = AppTema.tacticoOscuro();
    expect(
        tema.switchTheme.thumbColor!
            .resolve({WidgetState.selected}),
        AppColores.sobreMarca);
  });
}
