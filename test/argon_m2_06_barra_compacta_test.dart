// ARGÓN M2-06 (SOLO EL RESIDUAL adjudicado) — la
// cabecera plegada no tenía puerta manual: en una
// pestaña corta la regla anti-cinta la mantiene plegada
// y el usuario no podía recuperar la cabecera completa
// (Editar/Vender) sin cambiar de pestaña.
//
// Cazador: con la ficha bajada (cabecera plegada a la
// barra compacta), tocar la barra la DESPLIEGA y sube
// arriba del todo. La migración a NestedScrollView NO
// procede (descartada en la adjudicación) y no se toca.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/ficha.dart';
import 'package:ironbody_gym/ui/ficha_secciones.dart';

import 'jornada_ayudas.dart';

Future<void> _drenar(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _quemarTimers(WidgetTester tester) async {
  await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 3)));
  await tester.pump();
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'M2-06 · tocar la barra compacta despliega la '
      'cabecera', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('clientes', 94, {
        'id': 94,
        'nombre': 'Barra M2',
        'estado': 'activo',
        'pagado_hasta': '2027-06-01',
        'telefono': '58112233',
        'carnet': '900115',
        'sexo': 'M',
      }, 1);
      for (var i = 1; i <= 6; i++) {
        await LocalDb.instance.upsertMirror('pagos', 9400 + i, {
          'id': 9400 + i,
          'cliente_id': 94,
          'fecha': '2026-11-0$i',
          'monto': 2000,
          'metodo': 'efectivo',
          'periodo': 'mensual',
        }, i);
      }
    });
    jornadaViewport(tester);

    await tester.pumpWidget(MaterialApp(
      theme: AppTema.claro(),
      home: const FichaScreen(clienteId: 94),
    ));
    await tester.pump();
    await _drenar(tester);
    expect(find.byType(CabeceraFicha), findsOneWidget,
        reason: 'al abrir, la cabecera completa está');

    // Bajar hasta plegar (la barra compacta sustituye a
    // la cabecera).
    for (var i = 0;
        i < 12 && find.byType(CabeceraFicha).evaluate().isNotEmpty;
        i++) {
      await tester.drag(
          find.byType(Scrollable).first, const Offset(0, -350));
      await _drenar(tester);
    }
    expect(find.byType(CabeceraFicha), findsNothing,
        reason: 'tras bajar, la cabecera se plegó a la '
            'barra compacta');

    // Tocar la barra (sobre el nombre): despliega.
    await tester.tap(find.text('Barra M2').first);
    await _drenar(tester);

    expect(find.byType(CabeceraFicha), findsOneWidget,
        reason: 'el toque en la barra compacta recupera '
            'la cabecera completa');
    await _quemarTimers(tester);
  });
}
