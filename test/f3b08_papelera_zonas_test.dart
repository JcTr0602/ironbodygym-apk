// F3B-08 (1.48): la «Papelera» de la ficha baja al final
// de la tarjeta de acciones, separada y rotulada como
// zona de peligro, con su explicación — nunca compacta
// junto a los botones seguros.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';

void main() {
  testWidgets('papelera separada y rotulada al final',
      (tester) async {
    var papelera = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TarjetaAccionesCliente(
              congelado: false,
              onCongelar: () {},
              onPapelera: () => papelera++,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Zona de peligro'), findsOneWidget);
    expect(find.text('A papelera'), findsOneWidget);
    expect(
        find.textContaining('se puede recuperar desde la '
            'Papelera del Panel'),
        findsOneWidget);
    // Orden: la acción segura va arriba; la zona de
    // peligro y su fila cierran la tarjeta.
    expect(
        tester.getTopLeft(find.text('Congelar')).dy,
        lessThan(tester.getTopLeft(find.text('Zona de peligro')).dy));
    expect(
        tester.getTopLeft(find.text('Zona de peligro')).dy,
        lessThan(tester.getTopLeft(find.text('A papelera')).dy));

    await tester.tap(find.text('A papelera'));
    expect(papelera, 1);
  });

  testWidgets('sin papelera no hay zona de peligro',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TarjetaAccionesCliente(
              congelado: false,
              onCongelar: null,
              onPapelera: null,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Zona de peligro'), findsNothing);
  });
}
