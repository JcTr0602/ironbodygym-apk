/// 1.50 (B9a-02, CONFIRMADA) — el anillo de selección de
/// TarjetaDecision usa el radio de la tarjeta que abraza
/// (AppRadio.tarjeta) y el fondo de selección es el tinte
/// de marca, no el primaryContainer del esquema.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B9a-02: anillo con radio de tarjeta y tinte de marca',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: TarjetaDecision(
          icono: Icons.person_rounded,
          titulo: 'Ana',
          chipEstado: ChipEstado(
              texto: 'Al día', significado: SignificadoChip.exito),
          seleccionada: true,
        ),
      ),
    ));
    await tester.pump();
    final contenedores = tester
        .widgetList<Container>(find.byType(Container))
        .where((c) =>
            c.decoration is BoxDecoration &&
            (c.decoration as BoxDecoration).border != null)
        .toList();
    expect(contenedores, isNotEmpty);
    final deco = contenedores.first.decoration as BoxDecoration;
    expect(deco.borderRadius,
        BorderRadius.circular(AppRadio.tarjeta));
    // La tarjeta interior pinta el tinte de selección de
    // la marca, no el primaryContainer cobalto del tema.
    final tarjetas = tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .where((d) => d.color != null)
        .toList();
    final esquema = Theme.of(tester.element(find.byType(TarjetaDecision)))
        .colorScheme;
    expect(
        tarjetas.any((d) => d.color == esquema.primaryContainer),
        isFalse);
    expect(
        tarjetas.any((d) =>
            d.color ==
            AppColores.naranja
                .withValues(alpha: AppOpacidad.seleccion)),
        isTrue);
  });
}
