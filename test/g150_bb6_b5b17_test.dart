/// 1.50 (B5b-17, CONFIRMADA) — IronAppBar declara su
/// fondo (el del appBarTheme de la casa, desde la
/// primitiva), FondoProfundidad abre con el token
/// fondoProfundidadSuperior (fuera el literal 0xFF10161E)
/// y CabeceraPegajosaSeccion lleva borde inferior como
/// BarraContexto.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/transversales.dart';

void main() {
  testWidgets('IronAppBar declara fondo, elevación y tintado',
      (tester) async {
    final tema = AppTema.tacticoOscuro();
    await tester.pumpWidget(MaterialApp(
      theme: tema,
      home: const Scaffold(appBar: IronAppBar(title: Text('T'))),
    ));
    final bar = tester.widget<AppBar>(find.byType(AppBar));
    expect(bar.backgroundColor, tema.appBarTheme.backgroundColor);
    expect(bar.backgroundColor, isNotNull);
    expect(bar.elevation, 0);
    expect(bar.surfaceTintColor, Colors.transparent);
  });

  testWidgets('FondoProfundidad: el degradado sale del token',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(body: FondoProfundidad()),
    ));
    final cajas = tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .where((d) => d.gradient is LinearGradient)
        .toList();
    expect(cajas, isNotEmpty);
    final grad = cajas.first.gradient! as LinearGradient;
    expect(grad.colors.first, AppColores.fondoProfundidadSuperior);
    expect(grad.colors.last, AppColores.pizarra);
  });

  testWidgets('CabeceraPegajosaSeccion lleva borde inferior',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: CabeceraPegajosaSeccion(titulo: 'Hoy'),
      ),
    ));
    final cont = tester.widget<Container>(
        find.ancestor(
            of: find.text('Hoy'), matching: find.byType(Container))
            .first);
    final deco = cont.decoration! as BoxDecoration;
    expect(deco.border, isNotNull);
    final inferior = (deco.border! as Border).bottom;
    expect(inferior.color, AppColores.borde(
        tester.element(find.byType(CabeceraPegajosaSeccion))));
  });
}
