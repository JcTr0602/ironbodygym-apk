/// 1.50 (B9a-08, CONFIRMADA) — un SelectorIron sin
/// opciones no abre una hoja vacía con título y X: dice
/// «Sin opciones disponibles».
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B9a-08: selector vacío lo dice', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: SelectorIron<String?>(
          valor: null,
          tituloPanel: 'Método',
          opciones: const [],
          alCambiar: (_) {},
        ),
      ),
    ));
    await tester.pump();
    await tester.tap(find.byType(SelectorIron<String?>));
    await tester.pumpAndSettle();
    expect(find.text('Sin opciones disponibles'), findsOneWidget);
  });
}
