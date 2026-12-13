/// 1.50 (B4b-08): el avatar de Pagaron enseña la inicial
/// durante la carga (ya conoce el nombre) y las filas
/// llevan ValueKey por id.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/pagaron_mes.dart';

void main() {
  testWidgets('avatar en carga: inicial, no silueta', (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: ClienteAvatarThumb(nombre: 'Yuniel García'),
      ),
    ));
    // Sin pump extra: la resolución de foto es asíncrona y
    // el primer frame es el de carga.
    expect(find.text('Y'), findsOneWidget);
    expect(find.byIcon(Icons.person_outline_rounded), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
