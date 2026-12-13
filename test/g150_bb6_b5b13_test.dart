/// 1.50 (B5b-13) — un solo pie de acción: el CTA de
/// FormularioIron vive sobre la misma superficie con
/// borde superior que BarraAccionFija (antes flotaba en
/// un SafeArea sin superficie ni borde, y las dos líneas
/// de estado — la de la barra y ResumenVivoPie — ya
/// comparten roles de texto/error desde A7e-16).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/transversales.dart';

void main() {
  testWidgets('FormularioIron: pie con superficie y borde superior '
      'a 384 dp', (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: FormularioIron(
          secciones: const [Text('Sección')],
          textoCta: 'Guardar',
          onCta: () {},
          resumen: const ResumenVivoPie(frase: 'Listo para guardar'),
        ),
      ),
    ));
    final pies = tester
        .widgetList<Container>(find.byType(Container))
        .where((c) {
      final d = c.decoration;
      return d is BoxDecoration &&
          d.border is Border &&
          (d.border as Border).top.color ==
              AppColores.bordeOscuro &&
          d.color == AppColores.grafitoTactico;
    });
    expect(pies, isNotEmpty);
    expect(find.text('Listo para guardar'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('BarraAccionFija conserva su pie (referencia)',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: BarraAccionFija(
          textoAccion: 'Guardar',
          onAccion: () {},
          estado: 'Todo listo',
        ),
      ),
    ));
    expect(find.text('Todo listo'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
