/// 1.50 (B5b-02) — un nombre, una anatomía: la tarjeta de
/// decisión de las COLAS (transversales) se llama
/// TarjetaDecisionCola y la de incidencias (componentes)
/// conserva TarjetaDecision. Ningún archivo declara ya
/// dos clases con el mismo nombre para la misma tarea.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/transversales.dart';

void main() {
  test('transversales declara TarjetaDecisionCola, no TarjetaDecision',
      () {
    final s = File('lib/ui/transversales.dart').readAsStringSync();
    expect(s.contains('class TarjetaDecisionCola'), isTrue);
    expect(s.contains('class TarjetaDecision extends'), isFalse);
    final c = File('lib/ui/componentes.dart').readAsStringSync();
    expect(c.contains('class TarjetaDecision extends'), isTrue);
  });

  testWidgets('TarjetaDecisionCola pinta su anatomía de cola',
      (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: TarjetaDecisionCola(
          datoPrincipal: 'Motivo del caso',
          estadoTexto: 'Pendiente',
          textoAccionPrimaria: 'Aprobar',
          textoAccionSecundaria: 'Descartar',
        ),
      ),
    ));
    expect(find.text('Motivo del caso'), findsOneWidget);
    expect(find.text('Pendiente'), findsOneWidget);
    expect(find.text('Aprobar'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
