/// 1.50 (B5b-12) — la opción elegida se distingue por la
/// FILA entera (fondo de tinte de selección + borde),
/// como en TarjetaDecision, no solo por un radio de
/// 22 px: en _elegirOpcionSelector y en
/// elegirModoEliminacion — el diálogo irreversible,
/// donde la señal era la más débil de los tres.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

BoxDecoration _decoDeFila(WidgetTester tester, String texto) {
  final cont = tester.widget<Container>(find
      .ancestor(of: find.text(texto), matching: find.byType(Container))
      .first);
  return cont.decoration as BoxDecoration;
}

void main() {
  testWidgets('selector: la fila elegida lleva fondo y borde',
      (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: SelectorIron<String>(
          valor: 'b',
          opciones: const [
            OpcionSelector('a', 'Opción A'),
            OpcionSelector('b', 'Opción B'),
          ],
          alCambiar: (_) {},
        ),
      ),
    ));
    await tester.tap(find.byType(SelectorIron<String>));
    await tester.pumpAndSettle();
    final deco = _decoDeFila(tester, 'Opción B');
    expect(
        deco.color,
        AppColores.naranja
            .withValues(alpha: AppOpacidad.seleccion));
    expect(deco.border, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('eliminación: la opción elegida lleva fondo y borde',
      (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () =>
                elegirModoEliminacion(ctx, titulo: 'Eliminar a Ana'),
            child: const Text('Abrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    final deco = _decoDeFila(
        tester, 'Eliminar conservando estadísticas');
    expect(
        deco.color,
        AppColores.naranja
            .withValues(alpha: AppOpacidad.seleccion));
    expect(deco.border, isNotNull);
    final titulo = tester
        .widget<Text>(find.text('Eliminar conservando estadísticas'));
    expect(titulo.style!.fontWeight, FontWeight.w700);
    expect(tester.takeException(), isNull);
  });
}
