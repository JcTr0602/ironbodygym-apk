/// 1.50 (B5b-11, MATIZADA) — el aviso flotante y el
/// persistente hablan el mismo lenguaje: para los
/// significados con fondo sólido de la casa (éxito,
/// alerta, error, info), la barra flotante lleva el
/// MISMO fondo *Fondo y el icono en blanco que
/// AvisoEstado, declarado en el ayudante (no heredado
/// en silencio del tema). Neutral y agotado — sin
/// equivalente persistente — conservan el fondo del
/// tema. Los iconos por significado de F2S-15 se
/// conservan donde no hay fondo sólido.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

Future<SnackBar> _barra(
    WidgetTester tester, SignificadoChip significado) async {
  await tester.pumpWidget(MaterialApp(
    theme: AppTema.tacticoOscuro(),
    home: Scaffold(
      body: Builder(
        builder: (ctx) => TextButton(
          onPressed: () =>
              mostrarSnack(ctx, 'Aviso de prueba', significado: significado),
          child: const Text('Lanzar'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('Lanzar'));
  await tester.pump();
  return tester.widget<SnackBar>(find.byType(SnackBar));
}

void main() {
  testWidgets('error flotante: fondo sólido de la casa', (tester) async {
    final barra = await _barra(tester, SignificadoChip.error);
    expect(barra.backgroundColor, AppColores.errorFondo);
    expect(barra.shape, isNotNull);
  });

  testWidgets('éxito flotante: fondo sólido de la casa', (tester) async {
    final barra = await _barra(tester, SignificadoChip.exito);
    expect(barra.backgroundColor, AppColores.exitoFondo);
  });

  testWidgets('neutral flotante: conserva el fondo del tema',
      (tester) async {
    final barra = await _barra(tester, SignificadoChip.neutral);
    expect(barra.backgroundColor, isNull);
  });
}
