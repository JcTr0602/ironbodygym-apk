/// 1.50 (B5b-14, MATIZADA) — la primitiva de diálogo se
/// completa: DialogoApp declara fondo y borde propios
/// (el fondo lo fijaba dialogTheme, pero la primitiva no
/// declaraba nada), el icono de aviso del diálogo
/// IRREVERSIBLE de eliminación lleva su color semántico
/// (salía en gris) y los ChoiceChip del diálogo «Ir a un
/// mes» declaran sus colores (salían sin tematizar).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('DialogoApp declara fondo y borde', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: DialogoApp(titulo: 'T', contenido: Text('C')),
      ),
    ));
    final dialogo = tester.widget<AlertDialog>(find.byType(AlertDialog));
    expect(dialogo.backgroundColor, AppColores.grafitoTactico);
    final forma = dialogo.shape as RoundedRectangleBorder;
    expect(forma.side.color, AppColores.bordeOscuro);
  });

  test('eliminación: el icono de aviso va en error', () {
    final s = File('lib/ui/componentes.dart').readAsStringSync();
    final i = s.indexOf('elegirModoEliminacion');
    final tramo = s.substring(i, i + 6500);
    expect(
        tramo.contains('colorIconoTitulo: AppColores.error'), isTrue);
  });

  test('chips de «Ir a un mes» con colores declarados', () {
    final s = File('lib/ui/componentes.dart').readAsStringSync();
    final i = s.indexOf('class _DialogoIrAMesState');
    final tramo = s.substring(i, i + 4200);
    expect(tramo.contains('selectedColor:'), isTrue);
    expect(tramo.contains('AppOpacidad.seleccion'), isTrue);
  });
}
