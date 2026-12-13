/// 1.50 (B6a-01, CONFIRMADA) — la palabra permanente del
/// estado en BandaSyncCabecera va en etiqueta (12), no
/// en minuscula (11): es texto operativo.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/widgets.dart';

void main() {
  testWidgets('B6a-01: la palabra de la banda en etiqueta',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: BandaSyncCabecera(
          estadoInicial: SyncStatus(
            phase: SyncPhase.error,
            lastOk: DateTime(2026, 12, 13),
            enLinea: false,
          ),
        ),
      ),
    ));
    await tester.pump();
    final textos = tester
        .widgetList<Text>(find.byType(Text))
        .where((t) => t.style?.fontSize == AppTexto.etiqueta.fontSize)
        .length;
    expect(textos, greaterThanOrEqualTo(1));
    final enMinuscula = tester
        .widgetList<Text>(find.byType(Text))
        .where((t) =>
            t.style?.fontSize == AppTexto.minuscula.fontSize &&
            (t.data ?? '').isNotEmpty)
        .length;
    expect(enMinuscula, 0);
  });
}
