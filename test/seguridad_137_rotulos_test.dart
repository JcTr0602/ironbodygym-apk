/// 1.37 · Frente de seguridad — rótulos acotados.
///
/// 137-06 (G-13, ADJ-18): dos rótulos sin acotar
/// desbordaban con textos largos o la escala grande del
/// sistema: el del carril de `DeslizarConfirmar` (56 dp
/// fijos) y la cadena del PIN de `modal_pin_acceso`
/// (display con letterSpacing 8 en un diálogo). Fijado
/// aquí en viewport estrecho y escala 1,45: sin
/// excepción, una sola línea y FittedBox gobernando.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/modal_pin_acceso.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

Widget _envolver(Widget hijo) {
  return MaterialApp(
    theme: AppTema.sol(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: const TextScaler.linear(1.45)),
      child: child!,
    ),
    home: Scaffold(body: Center(child: hijo)),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      '137-06 · DeslizarConfirmar con rótulo largo no '
      'desborda: una línea dentro de FittedBox', (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_envolver(SizedBox(
      width: 280,
      child: DeslizarConfirmar(
        texto: 'Desliza para liquidar el pendiente completo',
        habilitado: true,
        onConfirmar: () {},
      ),
    )));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull,
        reason: 'el carril no desborda con el rótulo largo');
    final rotulo = find.text('Desliza para liquidar el pendiente completo');
    expect(rotulo, findsOneWidget);
    expect(
        find.ancestor(of: rotulo, matching: find.byType(FittedBox)),
        findsOneWidget,
        reason: 'el rótulo lo acota un FittedBox');
    expect(t.widget<Text>(rotulo).maxLines, 1);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets(
      '137-06 · el PIN del modal se lee completo y '
      'acotado en pantalla estrecha', (t) async {
    t.view.physicalSize = const Size(360, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_envolver(Builder(
      builder: (context) => TextButton(
        onPressed: () =>
            mostrarModalPin(context, '582914', '53555123', 'Cliente Uno'),
        child: const Text('abrir'),
      ),
    )));
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull,
        reason: 'el diálogo no desborda con el PIN ancho');
    final pin = find.text('582914');
    expect(pin, findsOneWidget);
    expect(find.ancestor(of: pin, matching: find.byType(FittedBox)),
        findsOneWidget,
        reason: 'el PIN lo acota un FittedBox');
    expect(t.widget<Text>(pin).maxLines, 1);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  });
}
