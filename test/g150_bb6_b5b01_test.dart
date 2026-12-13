/// 1.50 (B5b-01, MATIZADA) — la primitiva se hace
/// autosuficiente donde el hueco era real: BotonSecundario
/// fija su frente y su borde (antes solo vivían en el
/// outlinedButtonTheme), BotonPeligro fija sus
/// deshabilitados y su forma, y el spinner de
/// GraficoBarrasDiarias declara su color. Lo que el tema
/// ya tapaba (fondo/forma del SnackBar) no se duplica:
/// queda asentado en el informe.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('BotonSecundario fija frente y borde propios', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
          body: BotonSecundario(texto: 'Volver', onPressed: null)),
    ));
    // Sin tema de botón que lo rescate: se bombea también
    // con un tema desnudo y el estilo debe venir de la
    // primitiva.
    await t.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: const Scaffold(
          body: BotonSecundario(texto: 'Volver', onPressed: null)),
    ));
    final boton = t.widget<OutlinedButton>(find.byType(OutlinedButton));
    final estilo = boton.style!;
    expect(estilo.side!.resolve({})!.color, AppColores.bordeOscuro);
    expect(estilo.foregroundColor!.resolve({WidgetState.disabled}),
        AppColores.deshabilitadoTextoOscuro);
  });

  test('BotonPeligro: deshabilitados y forma en la primitiva', () {
    final s = File('lib/ui/componentes.dart').readAsStringSync();
    final i = s.indexOf('class _BotonPeligroState');
    final tramo = s.substring(i, i + 1600);
    expect(tramo.contains('disabledForegroundColor'), isTrue);
    expect(tramo.contains('RoundedRectangleBorder'), isTrue);
  });

  test('el spinner del gráfico declara su color de marca', () {
    final s = File('lib/ui/componentes.dart').readAsStringSync();
    final i = s.indexOf('class GraficoBarrasDiarias');
    final tramo = s.substring(i, i + 7000);
    expect(
        tramo.contains('color: AppColores.textoNaranja(context)'),
        isTrue);
  });
}
