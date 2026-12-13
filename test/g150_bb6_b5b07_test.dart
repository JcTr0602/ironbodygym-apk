/// 1.50 (B5b-07) — la barra NO-hoy del gráfico se pinta
/// con tokens por brillo: en oscuro, grafito→extremo
/// grafito (sobre la pizarra); en claro, la pareja clara
/// (sobre el papel frío). Fuera el literal 0xFF3A4552
/// constante en ambos temas, que en oscuro se fundía
/// con el fondo y en claro era un grafito ajeno al papel.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

List<Map<String, dynamic>> _datos() => [
      {'fecha': '2026-12-11', 'total': 3},
      {'fecha': '2026-12-12', 'total': 5},
    ];

Future<List<Color>> _coloresBarras(
    WidgetTester tester, ThemeData tema) async {
  await tester.pumpWidget(MaterialApp(
    theme: tema,
    home: Scaffold(body: GraficoBarrasDiarias(datos: _datos())),
  ));
  await tester.pump(const Duration(milliseconds: 400));
  final gradientes = <Color>[];
  for (final c in tester.widgetList<Container>(
      find.descendant(
          of: find.byType(GraficoBarrasDiarias),
          matching: find.byType(Container)))) {
    final deco = c.decoration as BoxDecoration?;
    if (deco?.gradient is LinearGradient) {
      gradientes.addAll((deco!.gradient! as LinearGradient).colors);
    }
  }
  return gradientes;
}

void main() {
  test('sin literal 0xFF3A4552 en lib', () {
    final s = File('lib/ui/componentes.dart').readAsStringSync();
    expect(s.contains('0xFF3A4552'), isFalse);
    expect(s.contains('AppColores.barraInactiva'), isTrue);
  });

  testWidgets('en oscuro: barras inactivas grafito de token',
      (tester) async {
    final colores = await _coloresBarras(tester, AppTema.tacticoOscuro());
    expect(colores, contains(AppColores.grafitoTactico));
    expect(colores, contains(AppColores.barraInactivaExtremoOscuro));
  });

  testWidgets('en claro: barras inactivas con su pareja clara',
      (tester) async {
    final colores = await _coloresBarras(tester, AppTema.sol());
    expect(colores, contains(AppColores.barraInactivaClaro));
    expect(colores, contains(AppColores.barraInactivaExtremoClaro));
    expect(colores, isNot(contains(AppColores.grafitoTactico)));
  });
}
