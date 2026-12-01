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
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/cumpleanos.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

import 'jornada_ayudas.dart';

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

  group('N141-06-03 · Cumpleaños juzga con el año mirado',
      () {
    setUpAll(() async {
      await jornadaSetUpAll();
      await jornadaCargarRoboto();
    });

    testWidgets('mirando enero del año que viene, el '
        'regalado ESTE año no sale regalado ni con el '
        'botón apagado', (t) async {
      await jornadaPreparar(t);
      await jornadaSesionDueno(t);
      final hoy = ahoraHabana();
      await t.runAsync(() async {
        // Dos clientes de enero (día 15): el 77 con el
        // regalo del año EN CURSO sembrado (la meta
        // anual que lee _regaladosDelAnio) y el 78 sin
        // nada, como control.
        for (final id in [77, 78]) {
          await LocalDb.instance.upsertMirror('clientes', id, {
            'id': id,
            'nombre': 'Enero Caso $id',
            'estado': 'activo',
            'fecha_nacimiento': '1990-01-15',
            'protegido': 0,
            'pagado_hasta': '2027-06-01',
          }, id);
        }
        await LocalDb.instance.setMeta(
          'regalo_cumple_77_${hoy.year}',
          '{"anterior":"2026-12-01","nuevo":"2027-01-01"}',
        );
      });
      jornadaViewport(t);
      await t.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const CumpleanosScreen(),
      ));
      await jornadaDrenar(t, vueltas: 24, ms: 100);
      await t.tap(find.text('Mes completo'));
      await jornadaDrenar(t, vueltas: 12, ms: 100);
      // Avanzar el selector hasta enero del año que
      // viene (desde el mes en curso: 13 - mes toques).
      for (var i = 0; i < 13 - hoy.month; i++) {
        await t.tap(find.byTooltip('Mes siguiente'));
        await jornadaDrenar(t, vueltas: 8, ms: 100);
      }
      await jornadaEsperar(
          t, find.text('enero de ${hoy.year + 1}'));
      expect(find.text('Enero Caso 77'), findsOneWidget);
      expect(find.text('Enero Caso 78'), findsOneWidget);
      // En el año MIRADO nadie ha regalado nada: ni el
      // icono de «ya regalado», ni su tooltip, ni el
      // botón apagado del 77 (antes el regalo del año
      // en curso se heredaba y el botón salía null).
      expect(find.byIcon(Icons.card_giftcard_rounded),
          findsNothing);
      expect(find.byTooltip('Mes ya regalado este año'),
          findsNothing);
      expect(find.byIcon(Icons.redeem_rounded),
          findsNWidgets(2));
      final botones = t.widgetList<IconButton>(find.ancestor(
        of: find.byIcon(Icons.redeem_rounded),
        matching: find.byType(IconButton),
      ));
      expect(botones.every((b) => b.onPressed != null),
          isTrue,
          reason: 'ningún botón de regalar puede nacer '
              'deshabilitado por un regalo de otro año');
    });
  });
}
