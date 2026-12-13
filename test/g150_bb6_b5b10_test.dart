/// 1.50 (B5b-10) — BadgeEstado habla el mismo vocabulario
/// que ChipEstado: fondo de tinte FUERTE del significado
/// y borde del tinte (bordeTinte). Antes el badge no
/// llevaba borde y el sinPagos era un gris al 0,18 con
/// texto secundario, fuera de la familia.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

Future<BoxDecoration> _deco(
    WidgetTester tester, EstadoMembresia estado) async {
  await tester.pumpWidget(MaterialApp(
    theme: AppTema.tacticoOscuro(),
    home: Scaffold(body: BadgeEstado(estado: estado, texto: 'X')),
  ));
  final cont = tester.widget<Container>(find
      .descendant(
          of: find.byType(BadgeEstado),
          matching: find.byType(Container))
      .first);
  return cont.decoration as BoxDecoration;
}

void main() {
  testWidgets('badge al día: borde del tinte', (tester) async {
    final deco = await _deco(tester, EstadoMembresia.alDia);
    expect(deco.border, isNotNull);
    final borde = deco.border as Border;
    expect(
        borde.top.color,
        AppColores.exitoTextoOscuro
            .withValues(alpha: AppOpacidad.bordeTinte));
    expect(deco.color,
        AppColores.exito.withValues(alpha: AppOpacidad.tinteFuerte));
  });

  testWidgets('sinPagos: fondo desde su frente, no el gris suelto',
      (tester) async {
    final deco = await _deco(tester, EstadoMembresia.sinPagos);
    expect(
        deco.color,
        AppColores.textoSecundarioOscuro
            .withValues(alpha: AppOpacidad.tinteFuerte));
    expect(deco.border, isNotNull);
  });
}
