/// 1.50 (B5a-08) — el estado deshabilitado tiene receta en
/// TODOS los controles: checkbox y radio resuelven su rama
/// disabled con el par de la casa (antes caían al defecto
/// del framework), el botón tonal usa el MISMO par
/// deshabilitadoFondo/Texto que el resto de botones (antes
/// alfas onSurface 0,12/0,38) y el borde de error del campo
/// pesa 2 px como el de foco (antes 1 px). El slider ya
/// quedó fijado en B5a-04 y el interruptor ya tenía tokens.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('checkbox deshabilitado: par de la casa', () {
    final tema = AppTema.tacticoOscuro();
    final fill = tema.checkboxTheme.fillColor!;
    expect(fill.resolve({WidgetState.disabled}),
        AppColores.deshabilitadoTextoOscuro);
    expect(
        fill.resolve({WidgetState.disabled, WidgetState.selected}),
        AppColores.deshabilitadoTextoOscuro);
    expect(fill.resolve({WidgetState.selected}), AppColores.naranja);
  });

  test('radio deshabilitado: par de la casa', () {
    final tema = AppTema.tacticoOscuro();
    final fill = tema.radioTheme.fillColor!;
    expect(fill.resolve({WidgetState.disabled}),
        AppColores.deshabilitadoTextoOscuro);
    expect(fill.resolve({WidgetState.selected}), AppColores.naranja);
  });

  testWidgets('botón tonal deshabilitado: par de la casa', (t) async {
    late BuildContext ctx;
    await t.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox.shrink();
      }),
    ));
    final estilo = AppTema.estiloBotonTonal(ctx);
    expect(estilo.backgroundColor!.resolve({WidgetState.disabled}),
        AppColores.deshabilitadoFondoOscuro);
    expect(estilo.foregroundColor!.resolve({WidgetState.disabled}),
        AppColores.deshabilitadoTextoOscuro);
  });

  test('borde de error a 2 px en tema y en el kit', () {
    final tema = AppTema.tacticoOscuro();
    final error = tema.inputDecorationTheme.errorBorder
        as OutlineInputBorder;
    expect(error.borderSide.width, 2);
    final s = File('lib/ui/componentes.dart').readAsStringSync();
    expect(
        s.contains('color: Theme.of(context).colorScheme.error, width: 2'),
        isTrue);
  });
}
