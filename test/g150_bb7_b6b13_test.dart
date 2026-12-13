/// 1.50 (B6b-13, CONFIRMADA) — barrido mecánico a tokens
/// en los sitios verificados del CSV (BadgeEstado,
/// ChipEstado, avisos de carnet, elegirModoEliminacion,
/// TarjetaDecision, gráfico): 4→xs, 8→sm, 12→md. Los
/// literales sin token en la escala (6/2/10) quedan
/// nombrados en el informe, no se inventa token.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B6b-13: BadgeEstado separa con xs', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: BadgeEstado(estado: EstadoMembresia.alDia, texto: 'Al día'),
      ),
    ));
    final huecos = tester
        .widgetList<SizedBox>(find.byType(SizedBox))
        .where((b) => b.width == AppEspacio.xs)
        .length;
    expect(huecos, greaterThanOrEqualTo(1));
  });
}
