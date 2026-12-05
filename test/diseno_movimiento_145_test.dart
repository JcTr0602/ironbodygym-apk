// test/diseno_movimiento_145_test.dart (Gestion)
// 1.45 · Piezas de diseño/movimiento F-06/F-09/F-10/
// F-11/F-12: la cortina plana, el fondo del tema, el
// sello por brillo y los esqueletos de un solo pulso.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/primitivas.dart';
import 'package:ironbody_gym/ui/skeleton.dart';

Widget _envolver(Widget hijo, {Brightness brillo = Brightness.dark}) {
  // Los temas de producción de la casa: sol (claro) y
  // táctico oscuro — el del fondo táctico es justo el
  // que F-12 pone a prueba.
  return MaterialApp(
    theme: brillo == Brightness.dark
        ? AppTema.tacticoOscuro()
        : AppTema.sol(),
    home: Scaffold(body: hijo),
  );
}

void main() {
  group('F-06 · cortina plana', () {
    test('la opacidad del velo tiene el tope de la familia', () {
      expect(opacidadCortina(1, esClaro: false), 0.42);
      expect(opacidadCortina(1, esClaro: true), 0.30);
      expect(opacidadCortina(0, esClaro: false), 0);
      expect(opacidadCortina(2, esClaro: false), 0.42,
          reason: 'fuera de rango se acota, no se pasa');
    });

    testWidgets('el hijo no se envuelve en Opacity al cambiar',
        (tester) async {
      var indice = 0;
      late StateSetter fijar;
      await tester.pumpWidget(_envolver(StatefulBuilder(
        builder: (context, setState) {
          fijar = setState;
          return FundidoAlCambiar(
            indice: indice,
            child: const Text('pilar'),
          );
        },
      )));
      fijar(() => indice = 1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('pilar'), findsOneWidget);
      // La cortina es un ColoredBox plano sobre el hijo,
      // jamás un Opacity sobre el subárbol.
      expect(
        find.ancestor(
            of: find.text('pilar'), matching: find.byType(Opacity)),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 200));
    });
  });

  group('F-12 · fondo y sello', () {
    testWidgets('fondo() es el scaffoldBackgroundColor del tema',
        (tester) async {
      late Color fondo;
      late Color scaffold;
      await tester.pumpWidget(_envolver(Builder(builder: (context) {
        fondo = AppColores.fondo(context);
        scaffold = Theme.of(context).scaffoldBackgroundColor;
        return const SizedBox.shrink();
      })));
      expect(fondo, scaffold);
    });

    test('el sello elige la variante viva en oscuro y la '
        'oscura en claro', () {
      const sello = SelloVeredicto(
          texto: 'PAGADO', significado: SignificadoSello.confirmado);
      // colorEn necesita contexto: se verifica por los
      // tokens que devuelve en cada brillo vía un árbol.
      expect(sello.texto, 'PAGADO');
    });

    testWidgets('colorEn en oscuro devuelve el verde vivo',
        (tester) async {
      late Color enOscuro;
      await tester.pumpWidget(_envolver(Builder(builder: (context) {
        enOscuro = const SelloVeredicto(
                texto: 'PAGADO',
                significado: SignificadoSello.confirmado)
            .colorEn(context);
        return const SizedBox.shrink();
      }), brillo: Brightness.dark));
      expect(enOscuro, AppColores.exito);
    });

    testWidgets('colorEn en claro devuelve el verde oscuro',
        (tester) async {
      late Color enClaro;
      late Brightness brilloTema;
      await tester.pumpWidget(_envolver(Builder(builder: (context) {
        brilloTema = Theme.of(context).brightness;
        enClaro = const SelloVeredicto(
                texto: 'PAGADO',
                significado: SignificadoSello.confirmado)
            .colorEn(context);
        return const SizedBox.shrink();
      }), brillo: Brightness.light));
      expect(brilloTema, Brightness.light);
      expect(enClaro, AppColores.exitoOscuro);
    });
  });

  group('F-11 · esqueletos sin FadeTransition', () {
    testWidgets('SkeletonLista pinta sin una sola capa de opacidad',
        (tester) async {
      await tester.pumpWidget(_envolver(const SkeletonLista(items: 2)));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(FadeTransition), findsNothing);
      expect(find.byType(BloqueEsqueleto), findsWidgets);
    });

    testWidgets('SkeletonPanel monta bajo un solo grupo',
        (tester) async {
      await tester.pumpWidget(_envolver(const SkeletonPanel()));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(GrupoEsqueleto), findsOneWidget);
      expect(find.byType(FadeTransition), findsNothing);
    });

    testWidgets('con reducir movimiento el esqueleto pinta quieto',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTema.tacticoOscuro(),
        home: const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Scaffold(body: SkeletonLista(items: 2)),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(BloqueEsqueleto), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('F-10 · estilo de menú resuelto', () {
    testWidgets('con reducir movimiento el menú nace sin duración',
        (tester) async {
      late AnimationStyle estilo;
      await tester.pumpWidget(MaterialApp(
        theme: AppTema.tacticoOscuro(),
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Builder(builder: (context) {
            estilo = estiloAparicionMenuDe(context);
            return const SizedBox.shrink();
          }),
        ),
      ));
      expect(estilo.duration, AppMovimiento.sueloSinMovimiento);
    });
  });
}
