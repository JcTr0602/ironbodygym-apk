/// 1.50 (B5a-07) — UNA receta de «seleccionado»: tinte de
/// marca al peldaño AppOpacidad.seleccion con frente de
/// texto, en segmento, chip, barra de navegación, fila de
/// lista y tarjeta de decisión (que era la cuarta vía:
/// primaryContainer del esquema, cobalto en táctico).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('las cuatro recetas del tema coinciden en el peldaño', () {
    final tema = AppTema.tacticoOscuro();
    final receta =
        AppColores.naranja.withValues(alpha: AppOpacidad.seleccion);
    expect(tema.chipTheme.selectedColor, receta);
    expect(tema.listTileTheme.selectedTileColor, receta);
    expect(tema.navigationBarTheme.indicatorColor, receta);
    final seg = tema.segmentedButtonTheme.style!;
    expect(seg.backgroundColor!.resolve({WidgetState.selected}),
        receta);
  });

  testWidgets('TarjetaDecision seleccionada: tinte de marca, no '
      'primaryContainer', (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: TarjetaDecision(
          icono: Icons.info_rounded,
          titulo: 'Caso de prueba',
          chipEstado: const ChipEstado(
              texto: 'Pendiente',
              significado: SignificadoChip.alerta),
          seleccionada: true,
        ),
      ),
    ));
    final tarjeta = tester.widget<Tarjeta>(find.byType(Tarjeta));
    expect(
        tarjeta.color,
        AppColores.naranja
            .withValues(alpha: AppOpacidad.seleccion));
    expect(tarjeta.color,
        isNot(AppTema.tacticoOscuro().colorScheme.primaryContainer));
  });
}
