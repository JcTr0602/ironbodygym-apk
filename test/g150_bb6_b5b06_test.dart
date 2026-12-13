/// 1.50 (B5b-06) — el rojo crudo deja de ser texto
/// pequeño: los sitios que quedaban (rótulo «Zona de
/// peligro» y título «A papelera» de
/// TarjetaAccionesCliente) usan errorTexto(context).
/// Los otros tres sitios citados ya los fijó A7e-16 en
/// esta misma línea (BarraAccionFija, ResumenVivoPie y
/// ZonaRiesgo): se verifican aquí como evidencia.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('TarjetaAccionesCliente: ningún texto en error crudo', () {
    final s = File('lib/ui/componentes.dart').readAsStringSync();
    final i = s.indexOf('class TarjetaAccionesCliente');
    final tramo = s.substring(i, i + 5200);
    expect(tramo.contains('TextStyle(color: AppColores.error)'),
        isFalse);
    expect(
        tramo.contains("color: AppColores.error,\n                  fontWeight"),
        isFalse);
    expect(tramo.contains('AppColores.errorTexto(context)'), isTrue);
  });

  test('los sitios de transversales ya van en errorTexto (A7e-16)',
      () {
    final s = File('lib/ui/transversales.dart').readAsStringSync();
    // BarraAccionFija, ResumenVivoPie y ZonaRiesgo ya
    // resuelven su texto con el rol (evidencia del cierre
    // parcial previo de esta misma pieza).
    expect('AppColores.errorTexto(context)'.allMatches(s).length,
        greaterThanOrEqualTo(3));
  });

  testWidgets('«A papelera» se pinta con errorTexto a 384 dp',
      (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: TarjetaAccionesCliente(
          congelado: false,
          onCongelar: () {},
          onPapelera: () {},
        ),
      ),
    ));
    final titulo = tester.widget<Text>(find.text('A papelera'));
    expect(titulo.style!.color, AppColores.errorTextoOscuro);
    final rotulo = tester.widget<Text>(find.text('Zona de peligro'));
    expect(rotulo.style!.color, AppColores.errorTextoOscuro);
    expect(tester.takeException(), isNull);
  });
}
