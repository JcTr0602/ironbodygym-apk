/// 1.41 (pieza 9): el pulido del DeslizarConfirmar y el
/// molde SelloVeredicto.
///
/// Del deslizador se fija el comportamiento del gesto:
/// - arrastrar hasta el final confirma UNA vez y la
///   barra se transforma (pulgar con ✓);
/// - soltar a mitad NO confirma y el pulgar REBOTA a su
///   sitio;
/// - un flick rápido con parte del carril recorrido
///   también confirma;
/// - deshabilitado no se mueve.
///
/// Del sello: un color por significado (pendiente =
/// alertaOscuro, el del «EN COLA» original · confirmado
/// = exitoOscuro · problema = errorOscuro · dorado =
/// el de Casa), el texto en mayúsculas y la inclinación
/// de la casa.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

Widget _envolver(Widget hijo, {bool oscuro = true}) {
  return MaterialApp(
    theme: oscuro ? AppTema.tacticoOscuro() : AppTema.sol(),
    home: Scaffold(
      body: Center(
        child: SizedBox(width: 360, child: hijo),
      ),
    ),
  );
}

Finder get _pulgar => find.byKey(const ValueKey('deslizar-pulgar'));

void main() {
  group('DeslizarConfirmar pulido', () {
    testWidgets('arrastrar hasta el final confirma una '
        'vez y el pulgar pasa a ✓', (t) async {
      var veces = 0;
      await t.pumpWidget(_envolver(DeslizarConfirmar(
        texto: 'Desliza para liquidar',
        habilitado: true,
        onConfirmar: () => veces++,
      )));
      await t.timedDrag(_pulgar, const Offset(340, 0),
          const Duration(milliseconds: 600));
      await t.pumpAndSettle();
      expect(veces, 1);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget,
          reason: 'la barra se transformó en su estado de '
              'éxito: el pulgar lleva el ✓');
    });

    testWidgets('soltar a mitad no confirma y el pulgar '
        'rebota al inicio', (t) async {
      var veces = 0;
      await t.pumpWidget(_envolver(DeslizarConfirmar(
        texto: 'Desliza para liquidar',
        habilitado: true,
        onConfirmar: () => veces++,
      )));
      final xInicial = t.getCenter(_pulgar).dx;
      await t.timedDrag(_pulgar, const Offset(140, 0),
          const Duration(milliseconds: 700));
      await t.pumpAndSettle();
      expect(veces, 0);
      // El rebote elástico termina: el pulgar está en casa.
      expect(t.getCenter(_pulgar).dx, closeTo(xInicial, 1.5));
    });

    testWidgets('un flick rápido confirma sin recorrer '
        'todo el carril', (t) async {
      var veces = 0;
      await t.pumpWidget(_envolver(DeslizarConfirmar(
        texto: 'Desliza para liquidar',
        habilitado: true,
        onConfirmar: () => veces++,
      )));
      await t.fling(_pulgar, const Offset(120, 0), 1200);
      await t.pumpAndSettle();
      expect(veces, 1);
    });

    testWidgets('deshabilitado no confirma ni por flick',
        (t) async {
      var veces = 0;
      await t.pumpWidget(_envolver(DeslizarConfirmar(
        texto: 'Desliza para liquidar',
        habilitado: false,
        onConfirmar: () => veces++,
      )));
      await t.fling(_pulgar, const Offset(300, 0), 1500);
      await t.pumpAndSettle();
      expect(veces, 0);
    });
  });

  group('SelloVeredicto', () {
    Color colorBorde(WidgetTester t) {
      final c = t.widget<Container>(find
          .descendant(
              of: find.byType(SelloVeredicto),
              matching: find.byType(Container))
          .first);
      return (c.decoration! as BoxDecoration).border!.top.color;
    }

    testWidgets('un color por significado', (t) async {
      await t.pumpWidget(_envolver(const SelloVeredicto(
          texto: 'EN COLA',
          significado: SignificadoSello.pendiente)));
      expect(colorBorde(t), AppColores.alertaOscuro,
          reason: 'pendiente = el ámbar del EN COLA original');
      await t.pumpWidget(_envolver(const SelloVeredicto(
          texto: 'PAGADO',
          significado: SignificadoSello.confirmado)));
      expect(colorBorde(t), AppColores.exitoOscuro);
      await t.pumpWidget(_envolver(const SelloVeredicto(
          texto: 'VENCIDO',
          significado: SignificadoSello.problema)));
      expect(colorBorde(t), AppColores.errorOscuro);
      await t.pumpWidget(_envolver(const SelloVeredicto(
          texto: 'CASA', significado: SignificadoSello.dorado)));
      expect(colorBorde(t), const Color(0xFFD9A441),
          reason: 'dorado en tema oscuro = el #D9A441 de Casa');
      await t.pumpWidget(_envolver(
          const SelloVeredicto(
              texto: 'CASA',
              significado: SignificadoSello.dorado),
          oscuro: false));
      // MaterialApp anima el cambio de tema
      // (AnimatedTheme): el brillo nuevo solo se asienta
      // al avanzar el reloj del test.
      await t.pumpAndSettle();
      expect(colorBorde(t), AppColores.casaMarco,
          reason: 'dorado en tema claro = casaMarco, el '
              'que se lee sobre fondo claro');
    });

    testWidgets('el texto se estampa en mayúsculas e '
        'inclinado', (t) async {
      await t.pumpWidget(_envolver(const SelloVeredicto(
          texto: 'en cola',
          significado: SignificadoSello.pendiente)));
      expect(find.text('EN COLA'), findsOneWidget);
      final rot = t.widget<Transform>(find
          .descendant(
              of: find.byType(SelloVeredicto),
              matching: find.byType(Transform))
          .first);
      // La matriz de rotación −0,18: el seno vive en [1].
      expect(rot.transform.storage[1],
          closeTo(-0.1790, 0.001));
    });
  });
}
