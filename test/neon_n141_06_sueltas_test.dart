/// Cazadores de las correcciones del pase Neon N141-06
/// (piezas sueltas), según ADJ_N141-06:
/// - -05: ScrollPropioConPista escucha también la
///   métrica inicial (ScrollMetricsNotification): sin
///   desborde, la pista derecha no puede quedar pintada.
/// - -03: la pestaña del mes de Cumpleaños juzga sus
///   tarjetas con el AÑO MIRADO (felicitado/regalado de
///   ese año), no con el año en curso; el candado de la
///   acción de regalar no se toca.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

void main() {
  group('N141-06-05 · ScrollPropioConPista sin desborde', () {
    Future<void> montar(WidgetTester t,
        {required double anchoVista,
        required double anchoContenido}) async {
      t.view.physicalSize = Size(anchoVista, 800);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ScrollPropioConPista(
            colorFondo: Colors.white,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(width: anchoContenido, height: 50),
            ),
          ),
        ),
      ));
      await t.pumpAndSettle();
    }

    double opacidadDerecha(WidgetTester t) {
      final pistas = t.widgetList<AnimatedOpacity>(
        find.descendant(
          of: find.byType(ScrollPropioConPista),
          matching: find.byType(AnimatedOpacity),
        ),
      );
      // La primera pista del Stack es la de la derecha.
      return pistas.first.opacity;
    }

    testWidgets('contenido que NO desborda (1500×800): '
        'la pista derecha se apaga con la métrica inicial',
        (t) async {
      await montar(t, anchoVista: 1500, anchoContenido: 100);
      expect(opacidadDerecha(t), 0,
          reason: 'sin nada que desplazar, la pista no '
              'puede anunciar «hay más» para siempre');
    });

    testWidgets('control con desborde real (360): la '
        'pista derecha SÍ anuncia', (t) async {
      await montar(t, anchoVista: 360, anchoContenido: 2000);
      expect(opacidadDerecha(t), 1);
    });
  });
}
