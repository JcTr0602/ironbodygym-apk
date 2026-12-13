/// 1.50 (B5b-04) — UNA receta de «no activo» en los
/// botones: cargando NO es deshabilitado (BotonPrimario
/// conserva degradado y sombra mientras carga; el gris
/// del tema es solo para el botón sin acción), el
/// deshabilitado de toda la familia es el par
/// deshabilitadoFondo/Texto (BotonCobroRapidoFila y
/// FilaAccionesVenta incluidos — fuera la desaturación
/// con Opacity) y el spinner de carga va en el color del
/// frente de SU botón, no siempre en naranja.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('BotonPrimario con acción, cargando: degradado '
      'presente y spinner en sobreMarca', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: BotonPrimario(
          texto: 'Guardar',
          cargando: true,
          accion: () async {},
        ),
      ),
    ));
    final caja = tester.widget<DecoratedBox>(find
        .descendant(
            of: find.byType(BotonPrimario),
            matching: find.byType(DecoratedBox))
        .first);
    final deco = caja.decoration as BoxDecoration;
    expect(deco.gradient, AppColores.gradienteNaranja);
    expect(deco.boxShadow, isNotNull);
    final spinner = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator));
    expect(spinner.color, AppColores.sobreMarca);
  });

  testWidgets('BotonSecundario cargando: spinner en su frente',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: BotonSecundario(texto: 'Volver', cargando: true),
      ),
    ));
    final spinner = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator));
    expect(spinner.color, AppColores.textoOscuro);
  });

  testWidgets('BotonCobroRapidoFila deshabilitado: par de la casa',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: BotonCobroRapidoFila(onPressed: null),
      ),
    ));
    final cont = tester.widget<Container>(find
        .descendant(
            of: find.byType(BotonCobroRapidoFila),
            matching: find.byType(Container))
        .first);
    final deco = cont.decoration as BoxDecoration;
    expect(deco.color, AppColores.deshabilitadoFondoOscuro);
    expect(deco.gradient, isNull);
  });

  test('FilaAccionesVenta: sin Opacity para deshabilitar', () {
    final s = File('lib/ui/componentes.dart').readAsStringSync();
    final i = s.indexOf('class FilaAccionesVenta');
    final tramo = s.substring(i, i + 9000);
    expect(tramo.contains('Opacity('), isFalse);
    expect(tramo.contains('deshabilitadoFondoDe'), isTrue);
    expect(tramo.contains('deshabilitadoTextoDe'), isTrue);
  });
}
