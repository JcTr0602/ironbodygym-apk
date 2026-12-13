/// 1.50 (B6b-01, MATIZADA) — estados y pie del gráfico de
/// barras suben de minuscula (11) a metadato (12) y el
/// slot central del pie se centra. La cifra de hoy se
/// queda en su barra (sacarla no está probado en captura).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B6b-01: pie del gráfico en metadato y centrado',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: GraficoBarrasDiarias(
          datos: const [
            {'fecha': '2026-12-01', 'total': 5},
            {'fecha': '2026-12-02', 'total': 9},
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final max = tester.widget<Text>(find.textContaining('máx 9'));
    expect(max.style!.fontSize, AppTexto.metadato.fontSize);
    expect(max.textAlign, TextAlign.center);
  });

  testWidgets('B6b-01: el estado vacío en metadato', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: GraficoBarrasDiarias(datos: []),
      ),
    ));
    final vacio =
        tester.widget<Text>(find.text('Sin actividad en el período'));
    expect(vacio.style!.fontSize, AppTexto.metadato.fontSize);
  });
}
