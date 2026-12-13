/// 1.50 (B5a-10) — el alto contraste deja de cumplirse
/// solo en fondo/superficie/borde: texto() y
/// textoSecundario() resuelven el puro del tema en HC y
/// los subtemas AppBar y SnackBar tienen rama HC propia.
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
  testWidgets('texto en HC oscuro: blanco puro', (t) async {
    final ctx = await _ctx(t, AppTema.oscuroAltoContraste());
    expect(AppColores.texto(ctx), Colors.white);
    expect(AppColores.textoSecundario(ctx), Colors.white);
  });

  testWidgets('texto en HC claro: negro puro', (t) async {
    final ctx = await _ctx(t, AppTema.claroAltoContraste());
    expect(AppColores.texto(ctx), Colors.black);
    expect(AppColores.textoSecundario(ctx), Colors.black);
  });

  testWidgets('texto sin HC no se mueve', (t) async {
    final ctx = await _ctx(t, AppTema.tacticoOscuro());
    expect(AppColores.texto(ctx), AppColores.textoOscuro);
    expect(AppColores.textoSecundario(ctx),
        AppColores.textoSecundarioOscuro);
  });

  test('AppBar en HC: fondo y frente puros', () {
    final oscuro = AppTema.oscuroAltoContraste();
    expect(oscuro.appBarTheme.backgroundColor, Colors.black);
    expect(oscuro.appBarTheme.foregroundColor, Colors.white);
    final claro = AppTema.claroAltoContraste();
    expect(claro.appBarTheme.backgroundColor, Colors.white);
    expect(claro.appBarTheme.foregroundColor, Colors.black);
  });

  test('SnackBar en HC: superficie inversa pura', () {
    final oscuro = AppTema.oscuroAltoContraste();
    expect(oscuro.snackBarTheme.backgroundColor, Colors.white);
    expect(oscuro.snackBarTheme.contentTextStyle!.color, Colors.black);
    expect(oscuro.snackBarTheme.actionTextColor, Colors.black);
    final claro = AppTema.claroAltoContraste();
    expect(claro.snackBarTheme.backgroundColor, Colors.black);
    expect(claro.snackBarTheme.contentTextStyle!.color, Colors.white);
  });
}
