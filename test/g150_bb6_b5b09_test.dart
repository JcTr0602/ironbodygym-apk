/// 1.50 (B5b-09) — UNA receta de «icono en pastilla
/// tintada»: 38×38, radio md y tinte AppOpacidad.tinte
/// en ambos brillos. Era el mismo gesto con cuatro
/// recetas (badge 38/md/0,14-0,12 · cabecera de Acciones
/// 30/sm · sus filas 38/sm · TarjetaDecision 36/sm/0,15
/// · FilaLibro círculo de 28/0,15).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('IconoModuloBadge: 38, radio md, tinte único',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.sol(),
      home: Scaffold(
          body: IconoModuloBadge.naranja(Icons.star_rounded)),
    ));
    final cont = tester.widget<Container>(find
        .descendant(
            of: find.byType(IconoModuloBadge),
            matching: find.byType(Container))
        .first);
    expect(tester.getSize(find.byType(IconoModuloBadge)),
        const Size(38, 38));
    final deco = cont.decoration as BoxDecoration;
    expect(deco.borderRadius, BorderRadius.circular(AppRadio.md));
    expect(deco.color,
        AppColores.naranja.withValues(alpha: AppOpacidad.tinte));
  });

  testWidgets('TarjetaAccionesCliente: cabecera y filas con la '
      'receta única', (tester) async {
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
    // Las pastillas de la tarjeta (cabecera + 2 filas)
    // miden 38 con la receta única.
    final pastillas = tester
        .widgetList<Container>(find.descendant(
            of: find.byType(TarjetaAccionesCliente),
            matching: find.byType(Container)))
        .where((c) =>
            c.constraints?.maxWidth == 38 &&
            c.constraints?.maxHeight == 38)
        .length;
    expect(pastillas, greaterThanOrEqualTo(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('TarjetaDecision y FilaLibro: pastilla de 38',
      (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: Column(
          children: [
            TarjetaDecision(
              icono: Icons.info_rounded,
              titulo: 'Caso',
              chipEstado: ChipEstado(
                  texto: 'Pendiente',
                  significado: SignificadoChip.alerta),
            ),
            FilaLibro(
              icono: Icons.payments_rounded,
              concepto: 'Cobro',
              monto: '100',
            ),
          ],
        ),
      ),
    ));
    final pastillas = tester
        .widgetList<Container>(find.byType(Container))
        .where((c) =>
            c.constraints?.maxWidth == 38 &&
            c.constraints?.maxHeight == 38)
        .length;
    expect(pastillas, greaterThanOrEqualTo(2));
    expect(tester.takeException(), isNull);
  });
}
