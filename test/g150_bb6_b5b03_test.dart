/// 1.50 (B5b-03, MATIZADA) — solo la parte ejecutable:
/// DialogoApp e IronAppBar fijan elevation 0 (antes la
/// heredaban del framework/tema sin declararla). La
/// sombra de Tarjeta NO se retira: es diseño deliberado
/// y documentado (1.29 D-18 / 1.35 UX-09) y retirarla es
/// veredicto visual de Jc (propuesta en el informe).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('DialogoApp declara elevation 0', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: DialogoApp(
          titulo: 'Confirmar',
          contenido: Text('Cuerpo'),
        ),
      ),
    ));
    final dialogo = tester.widget<AlertDialog>(find.byType(AlertDialog));
    expect(dialogo.elevation, 0);
  });

  testWidgets('IronAppBar declara elevation 0 y sin tintado',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        appBar: IronAppBar(title: Text('Título')),
        body: SizedBox.shrink(),
      ),
    ));
    final barra = tester.widget<AppBar>(find.byType(AppBar));
    expect(barra.elevation, 0);
    expect(barra.scrolledUnderElevation, 0);
    expect(barra.surfaceTintColor, Colors.transparent);
  });
}
