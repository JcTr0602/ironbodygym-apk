// Gestión 1.46 · G146-11 «Versión visible» (orden de
// Jc, 2026-12-05 17:08; especificación común de las 4
// apps en ~/workspace/cola-123/VERSION_VISIBLE.md):
// el texto pintado es `v` + la versión que devuelve el
// paquete — probado con DOS versiones distintas: el
// texto sigue al dato, no a una constante — y el toque
// abre Actualizaciones (la puerta inyectada en el test
// es la misma firma que en producción ejecuta
// abrirActualizarApp, la puerta del menú de perfil).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/version_visible.dart';

Widget _envolver(Widget hijo) => MaterialApp(
      home: Scaffold(body: Column(children: [hijo])),
    );

void main() {
  group('G146-11 · textoVersionVisible (función pura)', () {
    test('v + versión, sin el número de build', () {
      expect(textoVersionVisible('1.46.0+108'), 'v1.46.0');
      expect(textoVersionVisible('0.4.3+20'), 'v0.4.3');
    });

    test('sin build también vale; sin lectura, vacío', () {
      expect(textoVersionVisible('2.0.0'), 'v2.0.0');
      expect(textoVersionVisible(''), '');
      expect(textoVersionVisible('  '), '');
    });
  });

  group('G146-11 · el pie en pantalla', () {
    testWidgets('pinta v + la versión del paquete (1.46.0+108)',
        (tester) async {
      final fuente = ValueNotifier<String?>('1.46.0+108');
      await tester.pumpWidget(_envolver(
          PieVersionVisible(escuchable: fuente, alTocar: () {})));
      expect(find.text('v1.46.0'), findsOneWidget);
    });

    testWidgets('con OTRA versión simulada, el texto la sigue '
        '(2.3.4+56 → v2.3.4): no es una constante',
        (tester) async {
      final fuente = ValueNotifier<String?>('2.3.4+56');
      await tester.pumpWidget(_envolver(
          PieVersionVisible(escuchable: fuente, alTocar: () {})));
      expect(find.text('v2.3.4'), findsOneWidget);
      expect(find.text('v1.46.0'), findsNothing);
    });

    testWidgets('sin lectura aún no pinta nada (ni hueco)',
        (tester) async {
      final fuente = ValueNotifier<String?>(null);
      await tester.pumpWidget(_envolver(
          PieVersionVisible(escuchable: fuente, alTocar: () {})));
      expect(find.byType(InkWell), findsNothing);
    });

    testWidgets('el toque abre Actualizaciones (la puerta '
        'recibe el toque)', (tester) async {
      var toques = 0;
      final fuente = ValueNotifier<String?>('1.46.0+108');
      await tester.pumpWidget(_envolver(PieVersionVisible(
          escuchable: fuente, alTocar: () => toques++)));
      await tester.tap(find.text('v1.46.0'));
      await tester.pump();
      expect(toques, 1);
    });
  });
}
