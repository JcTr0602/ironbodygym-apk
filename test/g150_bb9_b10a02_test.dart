/// 1.50 (B10a-02, CONFIRMADA) — el agarre de
/// DeslizarConfirmar ya no exige acertar el círculo
/// exacto de 56 dp: la zona de gesto se ensancha más
/// allá del pulgar pintado, y el carril se anuncia como
/// botón con estado habilitado.
library;

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

void main() {
  Future<void> montar(WidgetTester tester,
      {required bool habilitado,
      required VoidCallback onConfirmar}) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 400,
            child: DeslizarConfirmar(
              texto: 'Desliza para confirmar',
              habilitado: habilitado,
              onConfirmar: onConfirmar,
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
  }

  testWidgets(
      'B10a-02: un arrastre que nace FUERA del círculo (en su margen) confirma',
      (tester) async {
    var confirmaciones = 0;
    await montar(tester, habilitado: true, onConfirmar: () => confirmaciones++);
    final carril = tester.getRect(find.byKey(const ValueKey('deslizar-carril')));
    // El círculo ocupa los primeros 56 dp; el punto de
    // arranque está 14 dp a su derecha: antes no agarraba.
    final inicio = Offset(carril.left + 70, carril.center.dy);
    await tester.dragFrom(inicio, const Offset(500, 0));
    await tester.pumpAndSettle();
    expect(confirmaciones, 1);
  });

  testWidgets('B10a-02: el carril se anuncia botón habilitado/deshabilitado',
      (tester) async {
    final handle = tester.ensureSemantics();
    await montar(tester, habilitado: true, onConfirmar: () {});
    var nodo = tester.getSemantics(find.byKey(const ValueKey('deslizar-carril')));
    expect(nodo.flagsCollection.isButton, isTrue);
    expect(nodo.flagsCollection.isEnabled, ui.Tristate.isTrue);
    await montar(tester, habilitado: false, onConfirmar: () {});
    nodo = tester.getSemantics(find.byKey(const ValueKey('deslizar-carril')));
    expect(nodo.flagsCollection.isButton, isTrue);
    expect(nodo.flagsCollection.isEnabled, ui.Tristate.isFalse);
    handle.dispose();
  });
}
