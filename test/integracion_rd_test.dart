/// 1.32 · Paso de integración — riesgos de diseño
/// RD-1…RD-12 del inventario de superficies
/// (~/workspace/cola-123/gestion/inventario_superficies_132.md).
///
/// Dos familias de pruebas:
/// - MEDICIÓN a teléfono real (420×800 y 360 de ancho):
///   el control mide lo que el RD afirma (altos reales,
///   desbordes reales), no la intención del código.
/// - PINES ESTRUCTURALES sobre la fuente (patrón de la
///   casa: B-25/2, capa1 B-11/B-12) para lo que no se
///   puede montar sin la cáscara entera (pestañas de la
///   Ficha, botón compacto de Momento, avatar del marco).
///
/// RD-11 y RD-12 se cerraron por VERIFICACIÓN (chip de
/// estado textual en cada fila; toda hoja con campos va
/// sobre HojaAccion o aplica viewInsets): aquí queda el
/// pin de la hoja crítica y del chip textual.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/marco.dart';
import 'package:ironbody_gym/ui/primitivas.dart';
import 'package:ironbody_gym/ui/skeleton.dart';

String _fuente(String ruta) => File(ruta).readAsStringSync();

void main() {
  group('RD-1 · SegmentedButton con el tema de la app', () {
    testWidgets('ningún segmento queda por debajo de 48 dp',
        (tester) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTema.claro(),
          home: Scaffold(
            body: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'a', label: Text('Uno')),
                ButtonSegment(value: 'b', label: Text('Dos')),
              ],
              selected: const {'a'},
              onSelectionChanged: (_) {},
            ),
          ),
        ),
      );
      final size =
          tester.getSize(find.byType(SegmentedButton<String>));
      expect(size.height, greaterThanOrEqualTo(48),
          reason: 'RD-1: el suelo del tema era 44 (<48)');
    });

    test('el tema fija el suelo en 48×48', () {
      final diseno = _fuente('lib/ui/diseno.dart');
      expect(diseno.contains('Size(48, 48)'), isTrue,
          reason: 'segmentedButtonTheme.minimumSize');
    });
  });

  group('RD-4 · Dock del dueño a 360 dp', () {
    testWidgets(
        '«Suplemento» entero en una línea y pastillas uniformes',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTema.claro(),
          home: Scaffold(
            body: DockMostrador(
              esDueno: true,
              onCobrar: () {},
              onServicio: () {},
              onPase: () {},
              onInscribir: () {},
              onSuplemento: () {},
              onGasto: () {},
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull,
          reason: 'sin desborde a 360 dp');
      final claves = [
        'dock-cobrar',
        'dock-servicio',
        'dock-pase',
        'dock-inscribir',
        'dock-suplemento',
        'dock-gasto',
      ];
      final altos = <double>{};
      for (final c in claves) {
        final f = find.byKey(ValueKey(c));
        expect(f, findsOneWidget, reason: 'acción $c presente');
        altos.add(tester.getSize(f).height);
      }
      expect(altos, hasLength(1),
          reason: 'RD-4: todas las pastillas a la misma altura');
      final sup = find.text('Suplemento');
      expect(sup, findsOneWidget);
      expect(
        find.ancestor(of: sup, matching: find.byType(FittedBox)),
        findsOneWidget,
        reason: 'la etiqueta se encoge (scaleDown), no se parte',
      );
      expect(tester.widget<Text>(sup).maxLines, 1);
    });
  });

  group('RD-6 · SkeletonLista acotada', () {
    testWidgets('en alto limitado pinta solo las que caben',
        (tester) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTema.claro(),
          home: const Scaffold(
            body: SizedBox(
              height: 470,
              child: SkeletonLista(items: 5),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull,
          reason: 'RD-6: 5 tarjetas desbordaban ≈30 px');
      // 470 / 102 = 4 tarjetas; la 5ª no cabe. (La ranura
      // real es 102 desde la integración 1.38: la tarjeta
      // mide 94 con el borde de Tarjeta, no 92.)
      expect(find.byType(SkeletonTarjeta), findsNWidgets(4));
    });

    testWidgets('en alto infinito (dentro de scroll) salen todas',
        (tester) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTema.claro(),
          home: Scaffold(
            body: ListView(
              children: const [SkeletonLista(items: 5)],
            ),
          ),
        ),
      );
      expect(find.byType(SkeletonTarjeta), findsNWidgets(5));
    });
  });

  group('RD-8 · ScrollHorizontalConPista', () {
    testWidgets('la pista aparece y desaparece al llegar al final',
        (tester) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTema.claro(),
          home: const Scaffold(
            body: SizedBox(
              width: 200,
              child: ScrollHorizontalConPista(
                colorFondo: Colors.white,
                child: Row(
                  children: [
                    SizedBox(width: 150, height: 40),
                    SizedBox(width: 150, height: 40),
                    SizedBox(width: 150, height: 40),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      // E1-G3: desde 1.36 H-B1 (136-362) las dos pistas
      // viven montadas y se funden por opacidad (no
      // saltan): lo que se juzga es la OPACIDAD de cada
      // una, no cuántas cajas hay en el árbol.
      Finder degradados() => find.byWidgetPredicate((w) =>
          w is DecoratedBox &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).gradient is LinearGradient);
      double opacidadDe(Alignment begin) {
        final caja = degradados().evaluate().firstWhere((e) {
          final g = ((e.widget as DecoratedBox).decoration
                  as BoxDecoration)
              .gradient as LinearGradient;
          return g.begin == begin;
        });
        final op = caja.findAncestorWidgetOfExactType<AnimatedOpacity>();
        return op!.opacity;
      }

      expect(degradados(), findsNWidgets(2),
          reason: 'las dos pistas viven montadas (fundido)');
      expect(opacidadDe(Alignment.centerLeft), 1,
          reason: 'con contenido a la derecha, su pista se ve');
      expect(opacidadDe(Alignment.centerRight), 0,
          reason: 'sin nada a la izquierda, su pista se funde');
      await tester.drag(
          find.byType(SingleChildScrollView), const Offset(-400, 0));
      await tester.pumpAndSettle();
      expect(opacidadDe(Alignment.centerLeft), 0,
          reason: 'al final la pista derecha se funde');
      expect(opacidadDe(Alignment.centerRight), 1,
          reason: 'al final solo queda visible la pista '
              'izquierda, que degrada desde la izquierda');
    });
  });

  group('Pines estructurales', () {
    test('RD-2 · la pestaña de la Ficha tiene suelo de 48', () {
      final ficha = _fuente('lib/ui/ficha.dart');
      expect(ficha.contains('minHeight: 48'), isTrue);
    });

    test('RD-9 · el botón compacto de Momento mide 48 de alto', () {
      final ficha = _fuente('lib/ui/ficha.dart');
      // E1-G3: la altura de 48 se fija hoy en la forma de
      // la casa (136-284: mínimo, nunca fija) —
      // Size.fromHeight(48), no Size(0, 48).
      expect(ficha.contains('minimumSize: const Size.fromHeight(48)'),
          isTrue);
    });

    test('RD-3 · el avatar del marco suma 7 de aire (34+14=48)',
        () {
      final marco = _fuente('lib/ui/marco.dart');
      expect(marco.contains('EdgeInsets.all(7)'), isTrue);
      expect(marco.contains("ValueKey('marco-perfil')"), isTrue);
    });

    test('RD-5 · los chips de Buscar ya no usan densidad compacta',
        () {
      final buscar = _fuente('lib/ui/buscar.dart');
      // 1.38 (integración): G12 plegó los filtros de estado
      // del Directorio en su hoja (fuera _chipFiltro y su
      // fila permanente, regla de la casa); los chips que
      // quedan en Buscar son los de edad de la búsqueda
      // avanzada, y la garantía RD-5 — objetivo padded, sin
      // densidad compacta — se verifica sobre ellos.
      final iEdad = buscar.indexOf('Widget _chipEdad');
      expect(iEdad, greaterThanOrEqualTo(0));
      final cuerpoFiltros =
          buscar.substring(iEdad, iEdad + 700);
      expect(
          cuerpoFiltros
              .contains('MaterialTapTargetSize.padded'),
          isTrue);
      expect(cuerpoFiltros.contains('VisualDensity.compact'),
          isFalse);
      final pilar = _fuente('lib/ui/pilar_negocio.dart');
      final iEnlaces = pilar.indexOf('Widget _filaEnlaces');
      expect(iEnlaces, greaterThanOrEqualTo(0));
      final cuerpoEnlaces =
          pilar.substring(iEnlaces, iEnlaces + 3000);
      // F2E-35: los enlaces del pilar ya no son chips —
      // son filas-puerta en Tarjeta a ancho completo (su
      // área de toque es la fila entera, mayor que el
      // padded de 48 que el pin pedía al chip).
      // A7c-10: la fila-puerta se unificó en el
      // constructor compartido filaDestinoPilar (la
      // Tarjeta vive en él); _filaEnlaces delega.
      expect(cuerpoEnlaces.contains('filaDestinoPilar(context,'),
          isTrue);
      final iFila = pilar.indexOf('Widget filaDestinoPilar(');
      expect(iFila, greaterThanOrEqualTo(0));
      expect(
          pilar.substring(iFila, iFila + 700).contains('Tarjeta('),
          isTrue,
          reason: 'la fila-puerta compartida sigue siendo '
              'una Tarjeta a ancho completo');
      expect(cuerpoEnlaces.contains('ActionChip('), isFalse);
    });

    test('RD-5 · el conmutador de Suplementos sin compact', () {
      final sup = _fuente('lib/ui/suplementos.dart');
      // PIN-FIX-G41 (resolución del principal sobre
      // ADJ-N141-06): el pin se ACOTA a la vista suelta.
      // N141-06-01 (b175b74) introdujo el compacto SOLO
      // para la vista embebida — sin él el contador
      // quedaba a 0,0 dp a 360 dp (cazador:
      // neon_n141_06_sueltas_test) — y la suelta conserva
      // el RD-1 intacto. La garantía que queda fijada:
      //  · VisualDensity.compact aparece UNA sola vez
      //    en el archivo, dentro de _conmutadorVista y
      //    tras su parámetro `compacto` (que nace en
      //    false: apagado por defecto);
      //  · `compacto: true` se pasa UNA sola vez en todo
      //    el archivo, y dentro del bloque de la vista
      //    embebida (if (widget.embebida));
      //  · la llamada de la vista suelta sigue siendo
      //    _conmutadorVista() a secas.
      // Cualquier compacto fuera de la embebida (otra
      // densidad suelta, otro `compacto: true`, un
      // compacto fuera del conmutador) vuelve a fallar.
      expect('VisualDensity.compact'.allMatches(sup).length, 1);
      final iDef =
          sup.indexOf('Widget _conmutadorVista({bool compacto = false})');
      expect(iDef, greaterThanOrEqualTo(0));
      expect(
          sup
              .substring(iDef, iDef + 1200)
              .contains('VisualDensity.compact'),
          isTrue);
      expect('compacto: true'.allMatches(sup).length, 1);
      final iEmbebida = sup.indexOf('if (widget.embebida)');
      expect(iEmbebida, greaterThanOrEqualTo(0));
      final iCompacta = sup.indexOf('_conmutadorVista(compacto: true)');
      expect(iCompacta, greaterThan(iEmbebida));
      expect(sup.contains('_conmutadorVista()'), isTrue);
    });

    test('RD-7 · el título de Por Decidir se acota a 2 líneas',
        () {
      final pd = _fuente('lib/ui/por_decidir.dart');
      final i = pd.indexOf('Efectivo de ');
      expect(i, greaterThanOrEqualTo(0));
      final ventana = pd.substring(i, i + 500);
      expect(ventana.contains('maxLines: 2'), isTrue);
      expect(ventana.contains('TextOverflow.ellipsis'), isTrue);
    });

    test('RD-8 · ambos pilares usan la pieza con pista', () {
      // E1-G3: los pilares jubilaron sus tiras horizontales
      // (los filtros ocasionales van plegados, regla de la
      // casa) y ya no usan la pieza; la pieza sigue viva
      // donde quedan tiras reales: las de Listas. El pin
      // sigue a la pieza, no a los pilares jubilados.
      expect(
          _fuente('lib/ui/listas.dart')
              .contains('ScrollHorizontalConPista'),
          isTrue);
    });

    test('RD-10 · las insignias del marco usan el token mínimo',
        () {
      final marco = _fuente('lib/ui/marco.dart');
      expect(marco.contains('fontSize: 10'), isFalse);
      expect(marco.contains('AppTexto.minuscula'), isTrue);
    });

    test('RD-11 · el estado de la fila es un chip con texto',
        () {
      final buscar = _fuente('lib/ui/buscar.dart');
      expect(buscar.contains('chipEstadoFila'), isTrue);
      // 1.36 (136-233): el chip compone dato-primero
      // («Hace N días · venció …»); la fuente ya no trae
      // el «Venció » inicial que este test fijaba.
      // 1.39 (GC-03): la frase va SIN la fecha («Hace N días
      // · venció») y la fecha viaja aparte, en corto
      // (fmtFechaCorta), como segmento fijo de BadgeEstado.
      expect(buscar.contains('Hace '), isTrue);
      expect(buscar.contains('· venció'), isTrue);
      expect(buscar.contains('fmtFechaCorta'), isTrue);
      expect(buscar.contains('Vence '), isTrue);
    });

    test('RD-12 · la hoja crítica suma el viewInsets del teclado',
        () {
      final hoja = _fuente('lib/ui/hoja_accion.dart');
      expect(hoja.contains('viewInsets.bottom'), isTrue);
    });
  });
}
