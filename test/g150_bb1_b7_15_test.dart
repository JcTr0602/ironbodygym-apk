// 1.50 B7-15: sin acción, la tarjeta persistente no pinta botón.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/aviso_persistente.dart';

void main() {
  testWidgets('con onAccion null no hay FilledButton', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: TarjetaAvisoPersistente(
          icono: Icons.info_rounded,
          titulo: 'Estado',
          texto: 'Consecuencia en sencillo.',
          textoAccion: 'Hacer el paso',
          onAccion: null,
        ),
      ),
    ));
    expect(find.byType(FilledButton), findsNothing);
    expect(find.text('Estado'), findsOneWidget);
  });

  testWidgets('con acción, el botón vive y funciona', (tester) async {
    var toques = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TarjetaAvisoPersistente(
          icono: Icons.info_rounded,
          titulo: 'Estado',
          texto: 'Consecuencia en sencillo.',
          textoAccion: 'Hacer el paso',
          onAccion: () => toques++,
        ),
      ),
    ));
    expect(find.byType(FilledButton), findsOneWidget);
    await tester.tap(find.byType(FilledButton));
    expect(toques, 1);
  });
}
