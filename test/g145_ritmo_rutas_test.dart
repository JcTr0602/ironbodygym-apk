// Gestión 1.45 · Ritmo de rutas unificado (F-01/F-02/F-03
// + fuga de la adjudicación cruzada de diseño; decisión
// de Jc 2026-12-04): la familia entera a ~240 ms con la
// FORMA de las hermanas — entrada con fundido + subida
// de 24 dp reales, página cubierta que retrocede
// (0,985) bajo un velo, sin CurvedAnimation fugado y sin
// ningún MaterialPageRoute pelado fuera de RutaIron.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('F-03: el token de ruta es el ritmo unificado (240 ms)', () {
    expect(AppMovimiento.media, const Duration(milliseconds: 240));
    final ruta = RutaIron<void>(builder: (_) => const SizedBox());
    expect(ruta.transitionDuration, AppMovimiento.media);
    expect(ruta.reverseTransitionDuration, AppMovimiento.media);
  });

  test('F-01: ningún empuje pelado fuera de RutaIron (fuente)', () {
    final lib = Directory('lib');
    final ofensores = <String>[];
    for (final f in lib.listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final s = f.readAsStringSync();
      if (s.contains('MaterialPageRoute(') &&
          !s.contains('class RutaIron')) {
        ofensores.add(f.path);
      }
    }
    expect(ofensores, isEmpty,
        reason: 'todo empuje va por RutaIron: $ofensores');
  });

  test('fuga: la transición no crea CurvedAnimation (fuente)', () {
    final d = File('lib/ui/diseno.dart').readAsStringSync();
    final clase = d.substring(d.indexOf('class TransicionPaginaIron'));
    expect(clase.contains('CurvedAnimation('), isFalse,
        reason: 'la curva se evalúa en el builder, sin '
            'oyentes fugados por navegación');
    expect(clase.contains('disableAnimationsOf'), isTrue,
        reason: 'F-02: la guarda se lee por aspecto');
  });

  testWidgets('la forma: a mitad de empuje la cubierta retrocede '
      'con velo y la entrante sube con fundido', (tester) async {
    final llave = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: llave,
      theme: AppTema.sol(),
      home: const Scaffold(body: Text('BASE')),
    ));
    llave.currentState!.push(RutaIron<void>(
      builder: (_) => const Scaffold(body: Text('ENCIMA')),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // La entrante va envuelta en un Opacity < 1 (fundido
    // en curso) y la cubierta lleva el velo encima.
    final opacidades = tester
        .widgetList<Opacity>(find.byType(Opacity))
        .map((o) => o.opacity)
        .toList();
    expect(opacidades.any((o) => o > 0 && o < 1), isTrue,
        reason: 'fundido de entrada en curso: $opacidades');
    expect(find.byType(ColoredBox), findsWidgets,
        reason: 'el velo de la página cubierta se pinta');
    await tester.pumpAndSettle();
    // Asentada: la entrante va desnuda (sin Opacity
    // permanente sobre la página).
    final encima = find.text('ENCIMA');
    expect(
        find.ancestor(of: encima, matching: find.byType(Opacity)),
        findsNothing);
  });

  testWidgets('con «Reducir movimiento» la ruta entra seca',
      (tester) async {
    final llave = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: llave,
      theme: AppTema.sol(),
      // El MediaQuery va SOBRE el Navigator (builder de
      // la app): las rutas leen su contexto del Navigator,
      // no el de la página base.
      builder: (context, hijo) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(disableAnimations: true),
        child: hijo!,
      ),
      home: const Scaffold(body: Text('BASE')),
    ));
    llave.currentState!.push(RutaIron<void>(
      builder: (_) => const Scaffold(body: Text('ENCIMA')),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('ENCIMA'), findsOneWidget);
    expect(
        find.ancestor(
            of: find.text('ENCIMA'),
            matching: find.byType(Opacity)),
        findsNothing);
  });
}
