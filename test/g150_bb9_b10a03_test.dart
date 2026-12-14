/// 1.50 (B10a-03, MATIZADA) — el «Cancelar» de
/// confirmarDeslizando deja de ser un OutlinedButton
/// estrecho alineado a la derecha con la receta del
/// tema: va a lo ancho con la receta de la casa (borde
/// 1,5, radio md, suelo 64×48), y los botones de la
/// hoja de monto llevan esa misma receta escrita.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

void main() {
  testWidgets('B10a-03: Cancelar de confirmarDeslizando, ancho y receta',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => confirmarDeslizando(
              ctx,
              titulo: 'Confirmar',
              mensaje: 'Mensaje',
              textoDeslizar: 'Desliza',
            ),
            child: const Text('abrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    final cancelar = find.widgetWithText(OutlinedButton, 'Cancelar');
    expect(cancelar, findsOneWidget);
    // A lo ancho: casi todo el ancho útil de la hoja
    // (400 − 2×24 de padding lg), no un botón estrecho.
    expect(tester.getSize(cancelar).width, greaterThan(320));
    final estilo = tester.widget<OutlinedButton>(cancelar).style!;
    final lado = estilo.side!.resolve(<WidgetState>{})!;
    expect(lado.width, 1.5);
    final minimo = estilo.minimumSize!.resolve(<WidgetState>{})!;
    expect(minimo, const Size(64, 48));
  });

  testWidgets('B10a-03: la hoja de monto lleva la receta en sus botones',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => mostrarHojaMontoPad(
              ctx,
              titulo: 'Importe',
              valorInicial: '100',
            ),
            child: const Text('abrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    final cancelar = find.widgetWithText(OutlinedButton, 'Cancelar');
    expect(cancelar, findsOneWidget);
    final estilo = tester.widget<OutlinedButton>(cancelar).style!;
    expect(estilo.side!.resolve(<WidgetState>{})!.width, 1.5);
    final aceptar = find.widgetWithText(FilledButton, 'Aceptar');
    expect(aceptar, findsOneWidget);
    final estiloAceptar = tester.widget<FilledButton>(aceptar).style!;
    expect(estiloAceptar.minimumSize!.resolve(<WidgetState>{}),
        const Size(64, 48));
  });
}
