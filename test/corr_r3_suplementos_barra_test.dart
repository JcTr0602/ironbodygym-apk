/// Corrección ronda 3 (Neon · gestion-tipo-sis) —
/// Suplementos: la cesión ADJ-SISG-06 cambió el
/// Text + Spacer() de la barra de resultados por
/// Flexible(Text) + SizedBox, y el conmutador de vista
/// (cuadrícula/lista) perdió su empuje a la derecha:
/// quedaba pegado al contador, a la izquierda.
///
/// Con Expanded el contador llena el hueco (y sigue
/// cediendo con elipsis a escala grande) y el conmutador
/// vuelve al borde derecho de su fila. Este test MIDE la
/// posición del conmutador contra el borde de la fila.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/suplementos.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'R3-SU1 · el conmutador de vista vuelve al borde '
      'derecho de la barra de resultados', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('suplementos', 5, {
        'id': 5,
        'nombre': 'Proteína de suero',
        'precio': 9500,
        'stock': 7,
      }, 1);
      await LocalDb.instance.upsertMirror('suplementos', 6, {
        'id': 6,
        'nombre': 'Creatina',
        'precio': 4500,
        'stock': 3,
      }, 2);
    });
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const SuplementosScreen(),
    ));
    await jornadaEsperar(tester, find.text('2 suplementos'));

    final conmutador = find.byType(SegmentedButton<bool>);
    expect(conmutador, findsOneWidget);
    final fila = find.ancestor(
        of: conmutador, matching: find.byType(Row));
    final bordeFila = tester.getRect(fila).right;
    final bordeConmutador = tester.getRect(conmutador).right;
    expect(bordeConmutador, closeTo(bordeFila, 2),
        reason: 'el conmutador toca el borde derecho de su '
            'fila (conmutador $bordeConmutador, fila '
            '$bordeFila); con Flexible quedaba a la izquierda, '
            'pegado al contador');
    // El contador sigue presente a la izquierda.
    expect(
        tester.getRect(find.text('2 suplementos')).left,
        lessThan(tester.getRect(conmutador).left));
  });
}
