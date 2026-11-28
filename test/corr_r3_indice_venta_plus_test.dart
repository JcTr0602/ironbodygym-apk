/// Corrección ronda 3 (Neon · gestion-tipo-sis) — Índice
/// de secciones (SISG-08): el estado vivo de la puerta
/// «Venta y métodos del App Plus» se leía SOLO en
/// initState; tras entrar a PreciosMetodoScreen, cambiar
/// un interruptor y volver, la fila seguía enseñando el
/// estado viejo.
///
/// Ahora el toque espera la vuelta y relee el estado si
/// la puerta tocada es la del Plus. Este test cambia los
/// ajustes por la vía real de guardado (setAjustes) con
/// la pantalla del Plus abierta de por medio y afirma
/// que el detalle de la fila se actualiza al volver.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/indice_secciones.dart';
import 'package:ironbody_gym/ui/panel_resto_caja.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'R3-G8 · el detalle de la puerta del Plus se relee '
      'al volver de su pantalla', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.setAjustes({
        'plus_venta_activa': false,
        'plus_venta_transferencia': true,
        'plus_venta_cripto': false,
      });
    });
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const IndiceSeccionesScreen(),
    ));
    // La lista es perezosa: la fila se construye al
    // desplazar hasta ella.
    final fila =
        find.byKey(const ValueKey('indice-venta_plus'));
    await tester.scrollUntilVisible(fila, 120, maxScrolls: 40);
    await jornadaEsperar(tester, find.text('Venta apagada'));

    // El cambio «ocurre» mientras la pantalla del Plus
    // está abierta: se guarda por la vía real.
    await tester.runAsync(() async {
      await LocalDb.instance.setAjustes({
        'plus_venta_activa': true,
        'plus_venta_transferencia': true,
        'plus_venta_cripto': false,
      });
    });

    await tester.ensureVisible(fila);
    await jornadaDrenar(tester, vueltas: 3);
    await tester.tap(fila);
    await jornadaEsperar(
        tester, find.byType(PreciosMetodoScreen));
    await tester.pageBack();
    await jornadaEsperar(
        tester, find.text('Activa · Transferencia'));
    expect(find.text('Venta apagada'), findsNothing,
        reason: 'el detalle ya no es el estado de antes de '
            'entrar: se releyó al volver');
  });
}
