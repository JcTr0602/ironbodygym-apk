/// Corrección del pase Neon N141-01 (Gestión 1.41),
/// adjudicación ADJ_N141-01 — componentes.
///
/// N141-01-06 (MEDIO): el diálogo «Ir a un mes» de
/// SelectorMes creaba su TextEditingController FUERA del
/// diálogo y lo liberaba tras el await: si la pantalla
/// salía del árbol con el diálogo abierto, el dispose
/// caía con el campo aún montado. Ahora el diálogo es un
/// widget propio (_DialogoIrAMes) dueño del controlador,
/// con dispose en State.dispose() — el patrón de la casa.
/// Estos tests fijan el comportamiento (ir a un mes,
/// formato inválido, cancelar) y que desmontar el árbol
/// con el diálogo abierto no revienta.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/componentes.dart';

String _prefActual() => hoyHabanaIso().substring(0, 7);

Future<List<String>> _montarSelector(WidgetTester tester) async {
  final cambios = <String>[];
  final pref = _prefActual();
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SelectorMes(
        pref: pref,
        prefMaximo: pref,
        onCambio: cambios.add,
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return cambios;
}

Future<void> _abrirDialogo(WidgetTester tester) async {
  // El rótulo del mes en pantalla abre el diálogo.
  final nombre = nombreMesDePref(_prefActual());
  final rotulo =
      '${nombre[0].toUpperCase()}${nombre.substring(1)}';
  await tester.tap(find.text(rotulo));
  await tester.pumpAndSettle();
  expect(find.text('Ir a un mes'), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'N141-01-06 · «Ir» con un mes válido llama onCambio '
      'con el mes escrito', (tester) async {
    final cambios = await _montarSelector(tester);
    await _abrirDialogo(tester);
    await tester.enterText(find.byType(TextField), '2026-09');
    await tester.tap(find.text('Ir'));
    await tester.pumpAndSettle();
    expect(cambios, ['2026-09']);
    expect(find.text('Ir a un mes'), findsNothing);
  });

  testWidgets(
      'N141-01-06 · formato inválido: aviso y sin cambio',
      (tester) async {
    final cambios = await _montarSelector(tester);
    await _abrirDialogo(tester);
    await tester.enterText(find.byType(TextField), '2026-13');
    await tester.tap(find.text('Ir'));
    await tester.pumpAndSettle();
    expect(cambios, isEmpty);
    expect(
        find.textContaining('Escribe el mes como AAAA-MM'),
        findsOneWidget);
  });

  testWidgets(
      'N141-01-06 · Cancelar no cambia el mes',
      (tester) async {
    final cambios = await _montarSelector(tester);
    await _abrirDialogo(tester);
    await tester.enterText(find.byType(TextField), '2026-09');
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(cambios, isEmpty);
  });

  testWidgets(
      'N141-01-06 · desmontar el árbol con el diálogo '
      'abierto no revienta (el controlador muere con su '
      'diálogo)', (tester) async {
    await _montarSelector(tester);
    await _abrirDialogo(tester);
    await tester.enterText(find.byType(TextField), '2026-09');
    // La pantalla sale del árbol con el diálogo abierto
    // (el disparador del hallazgo: cambio de sesión).
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
