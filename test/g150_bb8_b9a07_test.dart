/// 1.50 (B9a-07, MATIZADA; fusión con B9b-08) — la forma
/// de los botones de la casa se declara en cada widget:
/// los tres hermanos ya fijaban md en su primitiva y
/// FilaAccionesVenta era el último que la heredaba del
/// tema sin decirlo.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B9a-07: FilaAccionesVenta declara forma md',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: FilaAccionesVenta(acciones: [
          AccionVenta(
            etiqueta: 'Cobrar',
            color: AppColores.naranja,
            onPressed: () {},
          ),
        ]),
      ),
    ));
    await tester.pump();
    final boton = tester.widget<FilledButton>(
        find.byType(FilledButton).first);
    final forma = boton.style?.shape?.resolve({});
    expect(forma, isA<RoundedRectangleBorder>());
    expect((forma as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(AppRadio.md));
  });
}
