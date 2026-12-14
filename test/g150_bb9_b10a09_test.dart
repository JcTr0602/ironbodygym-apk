/// 1.50 (B10a-09, MATIZADA) — los chevrons del
/// SelectorMes declaran su suelo de 48 en el widget:
/// la frontera entre chevron y rótulo (que lo declara
/// desde F2S-06) ya no es invisible.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';

void main() {
  testWidgets('B10a-09: ambos chevrons declaran 48×48', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SelectorMes(
          pref: '2026-09',
          prefMaximo: '2026-12',
          onCambio: (_) {},
        ),
      ),
    ));
    await tester.pump();
    for (final icono in [Icons.chevron_left_rounded, Icons.chevron_right_rounded]) {
      final f = find.widgetWithIcon(IconButton, icono);
      expect(f, findsOneWidget);
      final boton = tester.widget<IconButton>(f);
      expect(boton.constraints!.minWidth, 48);
      expect(boton.constraints!.minHeight, 48);
      expect(tester.getSize(f).height, greaterThanOrEqualTo(48));
    }
  });
}
