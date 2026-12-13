/// 1.50 (B5b-19, MATIZADA) — alineaciones: la
/// explicación de «A papelera» arranca a 54 (pastilla 38
/// + hueco 16, bajo el título de las filas), el divisor
/// Congelar/Papelera lleva el borde sutil de la casa, y
/// el detalle de FilaLibro se alinea con el concepto
/// (tras punto 10 + hueco 6 cuando hay método).
/// Captura de layout a 384 dp (ancho real del teléfono
/// de Jc).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('Acciones a 384 dp: divisor con color y explicación a 54',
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
    final divisor = tester.widget<Divider>(find.byType(Divider));
    expect(divisor.color, AppColores.bordeSutil(
        tester.element(find.byType(TarjetaAccionesCliente))));
    final explicacion = find.textContaining('El cliente sale');
    final padding = tester.widget<Padding>(find.ancestor(
        of: explicacion, matching: find.byType(Padding)).first);
    expect((padding.padding as EdgeInsets).left, 54);
    expect(tester.takeException(), isNull);
  });

  testWidgets('FilaLibro: el detalle se indenta bajo el concepto',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: FilaLibro(
          concepto: 'Venta de dosis',
          detalle: 'Detalle de la venta',
          monto: '500',
          metodo: 'efectivo',
        ),
      ),
    ));
    final detalle = find.text('Detalle de la venta');
    final padding = tester.widget<Padding>(
        find.ancestor(of: detalle, matching: find.byType(Padding))
            .first);
    final bordes = padding.padding as EdgeInsets;
    expect(bordes.left, 16);
    expect(bordes.top, AppEspacio.xs);
    // Y en pantalla: el detalle arranca donde el concepto.
    expect(tester.getTopLeft(detalle).dx,
        tester.getTopLeft(find.text('Venta de dosis')).dx);
  });
}
