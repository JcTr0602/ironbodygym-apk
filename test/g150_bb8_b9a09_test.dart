/// 1.50 (B9a-09, CONFIRMADA) — la única acción de un
/// estado vacío o de error va en el botón PRIMARIO de la
/// casa (es la única salida del estado), no en el
/// secundario.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B9a-09: EstadoError reintenta con BotonPrimario',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: EstadoError(
          titulo: 'Sin conexión',
          onReintentar: () {},
        ),
      ),
    ));
    await tester.pump();
    expect(find.widgetWithText(BotonPrimario, 'Reintentar'),
        findsOneWidget);
    expect(find.byType(BotonSecundario), findsNothing);
  });

  testWidgets('B9a-09: EstadoVacio actúa con BotonPrimario',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: EstadoVacio(
          icono: Icons.inbox_rounded,
          titulo: 'Nada por aquí',
          textoAccion: 'Añadir',
          onAccion: () {},
        ),
      ),
    ));
    await tester.pump();
    expect(find.widgetWithText(BotonPrimario, 'Añadir'),
        findsOneWidget);
    expect(find.byType(BotonSecundario), findsNothing);
  });
}
