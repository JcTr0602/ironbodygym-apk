/// 1.41 (pieza 4): la franja de filtros de Listas (la
/// TabBar «Hoy · Por vencer · 3 días · Atrasados…»)
/// rebotaba al inicio al soltar el dedo y no dejaba ver
/// las pestañas siguientes (campo de Jc, 2026-11-30).
///
/// Causa: la barra vivía envuelta en
/// ScrollHorizontalConPista, que crea SU
/// SingleChildScrollView alrededor — dos scrolls
/// horizontales anidados para el mismo gesto. El interno
/// (el de la TabBar, con la ventana tan ancha como el
/// contenido bajo el ancho sin límite del externo) no
/// puede desplazarse y se queda el arrastre.
///
/// Estos tests fijan el mecanismo y la cura:
/// - composición VIEJA: tras arrastrar, el scroll PROPIO
///   de la TabBar sigue en 0 y la última pestaña sigue
///   fuera de pantalla;
/// - composición NUEVA (ScrollPropioConPista: la pista
///   escucha las notificaciones del hijo, sin crear
///   ningún scroll): la TabBar se desplaza y SE QUEDA.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

const _pestanas = [
  'Hoy (1)',
  'Por vencer · 3 días (4)',
  'Atrasados -30d (9)',
  'Atrasados +30d (2)',
  'Al día (120)',
];

Widget _barra() => DefaultTabController(
      length: _pestanas.length,
      child: TabBar(
        isScrollable: true,
        tabs: [for (final t in _pestanas) Tab(text: t)],
      ),
    );

double _pixelsBarra(WidgetTester tester) {
  final s = tester.state<ScrollableState>(find.descendant(
      of: find.byType(TabBar), matching: find.byType(Scrollable)));
  return s.position.pixels;
}

Future<void> _pintar(WidgetTester tester, Widget envoltura) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: SizedBox(height: 48, child: envoltura)),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('composición vieja: la TabBar no se desplaza '
      'con el arrastre (el defecto)', (tester) async {
    await _pintar(
        tester,
        ScrollHorizontalConPista(
            colorFondo: Colors.white, child: _barra()));
    expect(_pixelsBarra(tester), 0);
    await tester.drag(find.byType(TabBar), const Offset(-220, 0));
    await tester.pumpAndSettle();
    // El scroll propio de la barra nunca se movió: la
    // última pestaña sigue fuera de la pantalla.
    expect(_pixelsBarra(tester), 0);
    expect(tester.getCenter(find.text('Al día (120)')).dx,
        greaterThan(360));
  });

  testWidgets('composición nueva: la franja se desplaza y '
      'se queda donde el dedo la deja', (tester) async {
    await _pintar(
        tester,
        ScrollPropioConPista(
            colorFondo: Colors.white, child: _barra()));
    // La franja entera mide ~1.390 dp: el arrastre largo la
    // recorre hasta dejar la última pestaña a la vista.
    await tester.drag(find.byType(TabBar), const Offset(-1100, 0));
    await tester.pumpAndSettle();
    expect(_pixelsBarra(tester), greaterThan(50),
        reason: 'la TabBar se desplazó con su propio scroll');
    final dxTrasArrastrar =
        tester.getCenter(find.text('Al día (120)')).dx;
    expect(dxTrasArrastrar, lessThan(360),
        reason: 'la última pestaña ya se ve');
    // Y se queda: sin gestos nuevos, la posición no vuelve.
    await tester.pump(const Duration(seconds: 1));
    expect(_pixelsBarra(tester), greaterThan(50));
    expect(tester.getCenter(find.text('Al día (120)')).dx,
        dxTrasArrastrar);
  });

  testWidgets('la pista nueva anuncia el desborde y se '
      'apaga al llegar al final', (tester) async {
    await _pintar(
        tester,
        ScrollPropioConPista(
            colorFondo: Colors.white, child: _barra()));
    AnimatedOpacity opacidadDe(IconData icono) =>
        tester.widget<AnimatedOpacity>(find.ancestor(
            of: find.byIcon(icono),
            matching: find.byType(AnimatedOpacity)));
    // Al abrir, hay más a la derecha: chevron encendido.
    expect(opacidadDe(Icons.chevron_right_rounded).opacity, 1);
    expect(opacidadDe(Icons.chevron_left_rounded).opacity, 0);
    // Al fondo del todo, la pista derecha se apaga y la
    // izquierda se enciende (las notificaciones del hijo
    // alimentan la pista).
    await tester.drag(find.byType(TabBar), const Offset(-1400, 0));
    await tester.pumpAndSettle();
    expect(opacidadDe(Icons.chevron_right_rounded).opacity, 0);
    expect(opacidadDe(Icons.chevron_left_rounded).opacity, 1);
  });
}
