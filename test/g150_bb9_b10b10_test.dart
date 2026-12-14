/// 1.50 (B10b-10, MATIZADA) — la tarjeta de la capa
/// del candado anuncia su scroll con su barra: cuando
/// el contenido no cabe, la barra está y el contenido
/// se desplaza; el velo absorbente sigue debajo
/// (F2F-15 no se toca).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/acceso_bloqueo.dart';
import 'package:ironbody_gym/ui/capa_candado.dart';

void main() {
  testWidgets('B10b-10: con contenido largo hay Scrollbar y el scroll vive',
      (t) async {
    t.view.physicalSize = const Size(360, 420);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(
      home: CapaCandado(
        bloqueo: BloqueoVigente(
          alcance: 'total',
          objetivo: null,
          mensaje: 'Pausa del dueño. '
              'Este mensaje es deliberadamente largo para '
              'que la tarjeta no quepa en una pantalla '
              'corta y su contenido tenga que desplazarse: '
              'la reactivación llega cuando el dueño la '
              'levante desde su panel.',
          expiraEn: null,
        ),
      ),
    ));
    await t.pump();
    final barra = find.byType(Scrollbar);
    expect(barra, findsOneWidget);
    final scroll = find.byType(SingleChildScrollView);
    expect(scroll, findsOneWidget);
    // La barra y el scroll comparten el controlador.
    expect(t.widget<Scrollbar>(barra).controller,
        t.widget<SingleChildScrollView>(scroll).controller);
    expect(
        t.widget<SingleChildScrollView>(scroll).controller, isNotNull);
    // Y el contenido se desplaza de verdad.
    final antes =
        t.widget<SingleChildScrollView>(scroll).controller!.offset;
    await t.drag(scroll, const Offset(0, -160));
    await t.pump();
    expect(t.widget<SingleChildScrollView>(scroll).controller!.offset,
        greaterThan(antes));
  });
}
