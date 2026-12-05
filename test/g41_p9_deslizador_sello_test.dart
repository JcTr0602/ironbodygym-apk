/// 1.41 (pieza 9): el pulido del DeslizarConfirmar y el
/// molde SelloVeredicto.
///
/// Del deslizador se fija el comportamiento del gesto:
/// - arrastrar hasta el final confirma UNA vez y la
///   barra se transforma (pulgar con ✓);
/// - soltar a mitad NO confirma y el pulgar REBOTA a su
///   sitio;
/// - un flick rápido SOLO confirma si ya pasó el suelo
///   del 40 % del carril (1.42 G142 — antes el 25 %: el
///   hallazgo N141-06-04 midió que en un diálogo de
///   dinero a 360 dp eso eran ~44 px y un flick de 55 dp
///   a 700 px/s ya confirmaba; el 40 % son ~70 px en
///   ese carril, el suelo que la propia adjudicación
///   sugería). Soltar JUSTO en el suelo NO confirma:
///   el suelo es estricto, hay que pasarlo;
/// - deshabilitado no se mueve.
///
/// Del sello: un color por significado, elegido por
/// brillo desde la 1.45 (F-12): en claro, pendiente =
/// alertaOscuro, el del «EN COLA» original · confirmado
/// = exitoOscuro · problema = errorOscuro; en oscuro,
/// las variantes luminosas de los mismos significados
/// (las *Oscuro no llegaban a AA sobre el grafito) ·
/// dorado = el de Casa en ambos. El texto en mayúsculas
/// y la inclinación de la casa.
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
      // 1.42 (G142): 140/304 = 0,46 — el arrastre YA pasó
      // el suelo del 40 %, pero es LENTO (~200 px/s) y no
      // llega al 92 %: pasar el suelo no basta, el flick
      // exige además velocidad. Sigue sin confirmar.
      expect(veces, 0);
      // El rebote elástico termina: el pulgar está en casa.
      expect(t.getCenter(_pulgar).dx, closeTo(xInicial, 1.5));
    });

    // 1.42 (G142): el carril del arnés mide 360 dp y el
    // recorrido útil es 360 − 56 = 304 px, así que el
    // suelo del 40 % son 121,6 px. Los flicks de estos
    // tests se calibran contra ese número.
    testWidgets('un flick rápido que supera el suelo del '
        '40 % confirma sin recorrer todo el carril',
        (t) async {
      var veces = 0;
      await t.pumpWidget(_envolver(DeslizarConfirmar(
        texto: 'Desliza para liquidar',
        habilitado: true,
        onConfirmar: () => veces++,
      )));
      // 1.42 (G142): este test CAMBIÓ a propósito. El
      // flick de la 1.41 era de 120 dp a 1200 px/s
      // (120/304 = 0,395 del carril): confirmaba con el
      // suelo del 25 % y YA NO confirma con el suelo del
      // 40 % — ese caso vive ahora en el test siguiente
      // («flick por debajo del suelo»). El flick que
      // confirma es el de 160 dp (160/304 = 0,53).
      await t.fling(_pulgar, const Offset(160, 0), 1200);
      await t.pumpAndSettle();
      expect(veces, 1);
    });

    testWidgets('un flick rápido por debajo del suelo NO '
        'confirma', (t) async {
      var veces = 0;
      await t.pumpWidget(_envolver(DeslizarConfirmar(
        texto: 'Desliza para liquidar',
        habilitado: true,
        onConfirmar: () => veces++,
      )));
      final xInicial = t.getCenter(_pulgar).dx;
      // 100/304 = 0,33 < 0,40, a 1200 px/s: rápido pero
      // corto — el caso de la 1.41 (flick de 120 dp) en
      // su versión aún más corta. No confirma y rebota.
      await t.fling(_pulgar, const Offset(100, 0), 1200);
      await t.pumpAndSettle();
      expect(veces, 0);
      expect(t.getCenter(_pulgar).dx, closeTo(xInicial, 1.5));
    });

    testWidgets('el suelo es estricto: flick a 121 dp '
        '(justo bajo el suelo) no confirma', (t) async {
      var veces = 0;
      await t.pumpWidget(_envolver(DeslizarConfirmar(
        texto: 'Desliza para liquidar',
        habilitado: true,
        onConfirmar: () => veces++,
      )));
      // 121/304 = 0,398 — 1 dp por debajo del suelo.
      await t.fling(_pulgar, const Offset(121, 0), 1200);
      await t.pumpAndSettle();
      expect(veces, 0);
    });

    testWidgets('el suelo es estricto: flick a 122 dp '
        '(justo sobre el suelo) sí confirma', (t) async {
      var veces = 0;
      await t.pumpWidget(_envolver(DeslizarConfirmar(
        texto: 'Desliza para liquidar',
        habilitado: true,
        onConfirmar: () => veces++,
      )));
      // 122/304 = 0,401 — 1 dp por encima del suelo.
      // (No hay test de flick a EXACTAMENTE 121,6 dp: la
      // igualdad en coma flotante lo haría inestable por
      // construcción; el par 121/122 es el borde real.)
      await t.fling(_pulgar, const Offset(122, 0), 1200);
      await t.pumpAndSettle();
      expect(veces, 1);
    });

    // Panel Neon 1.42 (P3-H4): el borde EXACTO del suelo.
    // El par 121/122 sobre 304 no distingue `>` de `>=`
    // (ambos operadores dan lo mismo a 0,398 y a 0,401).
    // Con un carril de 356 dp el recorrido útil es 300 px
    // y el 40 % son 120 px EXACTOS, sin error flotante:
    // un flick de 120 px deja el progreso en 0,40 justo —
    // si el operador muta a `>=`, este test lo caza.
    testWidgets('el suelo es estricto: flick a exactamente '
        'el 40 % (120 de 300 px) NO confirma', (t) async {
      var veces = 0;
      await t.pumpWidget(MaterialApp(
        theme: AppTema.tacticoOscuro(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 356,
              child: DeslizarConfirmar(
                texto: 'Desliza para liquidar',
                habilitado: true,
                onConfirmar: () => veces++,
              ),
            ),
          ),
        ),
      ));
      await t.fling(_pulgar, const Offset(120, 0), 1200);
      await t.pumpAndSettle();
      expect(veces, 0,
          reason: 'progreso == 0,40 exacto: el suelo es '
              'estricto (>) y soltar justo en él no confirma');
    });

    testWidgets('y un pelo sobre el suelo exacto (121 de '
        '300 px) sí confirma', (t) async {
      var veces = 0;
      await t.pumpWidget(MaterialApp(
        theme: AppTema.tacticoOscuro(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 356,
              child: DeslizarConfirmar(
                texto: 'Desliza para liquidar',
                habilitado: true,
                onConfirmar: () => veces++,
              ),
            ),
          ),
        ),
      ));
      await t.fling(_pulgar, const Offset(121, 0), 1200);
      await t.pumpAndSettle();
      expect(veces, 1,
          reason: '121/300 = 0,4033 > 0,40: pasado el suelo '
              'con velocidad, confirma');
    });

    testWidgets('soltar justo en el suelo (arrastre lento '
        'hasta el 40 %) no confirma', (t) async {
      var veces = 0;
      await t.pumpWidget(_envolver(DeslizarConfirmar(
        texto: 'Desliza para liquidar',
        habilitado: true,
        onConfirmar: () => veces++,
      )));
      final xInicial = t.getCenter(_pulgar).dx;
      // Arrastre LENTO hasta exactamente el suelo
      // (121,6 dp = 0,40 del recorrido): ni velocidad de
      // flick (~174 px/s) ni llegada al 92 %. Soltar
      // justo en el suelo no confirma — hay que pasarlo
      // Y con velocidad, o llegar al final.
      await t.timedDrag(_pulgar, const Offset(121.6, 0),
          const Duration(milliseconds: 700));
      await t.pumpAndSettle();
      expect(veces, 0);
      expect(t.getCenter(_pulgar).dx, closeTo(xInicial, 1.5));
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
      // 1.45 (F-12): los significados de estado eligen la
      // variante por brillo, como ya hacía el dorado. En
      // tema oscuro mandan las variantes luminosas (las
      // *Oscuro nacieron para leerse sobre papel claro y
      // sobre el grafito quedaban por debajo de AA); en
      // tema claro, las *Oscuro de siempre.
      await t.pumpWidget(_envolver(const SelloVeredicto(
          texto: 'EN COLA',
          significado: SignificadoSello.pendiente)));
      expect(colorBorde(t), AppColores.alerta,
          reason: 'pendiente en oscuro = el ámbar luminoso; '
              'el *Oscuro no llegaba a AA sobre grafito');
      await t.pumpWidget(_envolver(const SelloVeredicto(
          texto: 'PAGADO',
          significado: SignificadoSello.confirmado)));
      expect(colorBorde(t), AppColores.exito);
      await t.pumpWidget(_envolver(const SelloVeredicto(
          texto: 'VENCIDO',
          significado: SignificadoSello.problema)));
      expect(colorBorde(t), AppColores.error);
      await t.pumpWidget(_envolver(
          const SelloVeredicto(
              texto: 'EN COLA',
              significado: SignificadoSello.pendiente),
          oscuro: false));
      await t.pumpAndSettle();
      expect(colorBorde(t), AppColores.alertaOscuro,
          reason: 'pendiente en claro = el ámbar del '
              'EN COLA original, el que se lee sobre claro');
      await t.pumpWidget(_envolver(
          const SelloVeredicto(
              texto: 'PAGADO',
              significado: SignificadoSello.confirmado),
          oscuro: false));
      await t.pumpAndSettle();
      expect(colorBorde(t), AppColores.exitoOscuro);
      await t.pumpWidget(_envolver(
          const SelloVeredicto(
              texto: 'VENCIDO',
              significado: SignificadoSello.problema),
          oscuro: false));
      await t.pumpAndSettle();
      expect(colorBorde(t), AppColores.errorOscuro);
      await t.pumpWidget(_envolver(const SelloVeredicto(
          texto: 'CASA', significado: SignificadoSello.dorado)));
      // AnimatedTheme también anima la VUELTA a oscuro:
      // sin asentar el reloj, el brillo leído sigue siendo
      // el del tema claro anterior (casaMarco).
      await t.pumpAndSettle();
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
