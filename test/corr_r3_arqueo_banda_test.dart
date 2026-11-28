/// Corrección ronda 3 (Neon · gestion-tipo-sis) — Arqueo:
/// la banda grafito «PENDIENTE POR LIQUIDAR» (ADJ-SISG-01)
/// vivía FIJA en la columna exterior, por encima de la
/// lista: robaba alto permanente y no respondía al gesto
/// de refresco, a diferencia de las bandas de Nómina y
/// Panel, que forman parte del scroll.
///
/// Ahora la banda es el primer ítem de la lista de
/// entrenadores. Este test lo prueba dos veces: la banda
/// es descendiente de la lista, y al arrastrar la lista
/// la banda SE MUEVE con ella (antes quedaba clavada).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/arqueo.dart';

import 'jornada_ayudas.dart';

const _tidGabriel = 1403501391;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'R3-A1 · la banda del pendiente vive dentro de la '
      'lista y se desplaza con ella', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      final hoy = hoyHabanaIso();
      await LocalDb.instance.upsertMirror('pagos', 301, {
        'id': 301,
        'cliente_id': 20,
        'fecha': hoy,
        'monto': 2000,
        'metodo': 'efectivo',
        'telegram_user_id': _tidGabriel,
        'registrado_por': 'Gabriel',
      }, 1);
      await LocalDb.instance.upsertMirror('pagos', 302, {
        'id': 302,
        'cliente_id': 21,
        'fecha': hoy,
        'monto': 900,
        'metodo': 'efectivo',
        'telegram_user_id': _tidGabriel,
        'registrado_por': 'Gabriel',
      }, 2);
    });
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const ArqueoScreen(),
    ));
    await jornadaEsperar(
        tester, find.text('PENDIENTE POR LIQUIDAR'));

    // La banda es descendiente de la lista desplazable.
    expect(
        find.descendant(
            of: find.byType(ListView),
            matching: find.text('PENDIENTE POR LIQUIDAR')),
        findsOneWidget,
        reason: 'la banda forma parte del scroll, no de la '
            'columna fija exterior');

    // Y se mueve con la lista al arrastrar.
    final antes = tester.getTopLeft(find.text('PENDIENTE POR LIQUIDAR'));
    await tester.drag(find.byType(ListView).first,
        const Offset(0, -160));
    await jornadaDrenar(tester, vueltas: 4);
    final despues =
        tester.getTopLeft(find.text('PENDIENTE POR LIQUIDAR'));
    expect(despues.dy, lessThan(antes.dy),
        reason: 'la banda sube con la lista (antes '
            '${antes.dy}, después ${despues.dy}); fija '
            'quedaría clavada en su sitio');
  });
}
