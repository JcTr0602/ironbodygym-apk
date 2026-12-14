/// 1.50 (B10b-09, CONFIRMADA) — los tres campos del
/// diálogo del PIN respiran con el aire de formulario
/// de la casa (md = 16), no con 8 dp pegados.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/dialogo_pin.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B10b-09: entre campo y campo hay 16 dp', (t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DialogoConfigurarPin(
          tienePin: true,
          verificarActual: (_) async => true,
          quitarPinActual: () async {},
        ),
      ),
    ));
    await t.pumpAndSettle();
    final campos = find.byType(CampoTexto);
    expect(campos, findsNWidgets(3));
    // Los separadores ENTRE campos son SizedBox de md
    // (16): se miden los separadores mismos, no la caja
    // del campo (que lleva su propio aire interno).
    final separadores = t
        .widgetList<SizedBox>(find.descendant(
          of: find.byType(DialogoConfigurarPin),
          matching: find.byType(SizedBox),
        ))
        .where((s) => s.height == AppEspacio.md)
        .length;
    expect(separadores, greaterThanOrEqualTo(2));
    // Y el hueco visible entre campos crece frente a
    // los 8 de antes (medido: 12 con el aire interno).
    final hueco = t.getTopLeft(campos.at(1)).dy -
        t.getBottomLeft(campos.at(0)).dy;
    expect(hueco, greaterThan(8));
  });
}
