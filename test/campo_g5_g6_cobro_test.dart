/// CAMPO-G5 + CAMPO-G6 (1.37, carril cobro práctico) — costura
/// de las pantallas ENSAMBLADAS, no de las piezas sueltas.
///
/// G5: en la ficha de un cliente VENCIDO el botón primario de
/// la barra fija es «Cobrar» (el diálogo completo: período,
/// método — también transferencia — y monto) y la renovación
/// rápida queda como acción secundaria visible, con su flujo
/// intacto (directo a Preview). Antes el primario era
/// «Renovar» y el cobro completo no tenía botón en ese estado.
///
/// G6: el listado general del pilar Clientes (el Directorio,
/// BuscarScreen) lleva el botón circular de cobro rápido por
/// fila — el mismo patrón que Listas — también para el cliente
/// al día y para el vencido sin teléfono (cuyo «Cobrar» quedaba
/// tapado tras el menú ⋮). La Cuenta a la Casa no recibe el
/// botón por ninguna de las dos vías nuevas.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/ficha.dart';

import 'jornada_ayudas.dart';

String _isoDentroDe(int dias) =>
    isoHabana(ahoraHabana().add(Duration(days: dias))).substring(0, 10);

Future<void> _sembrarCliente(
  int id,
  String nombre, {
  required String? pagadoHasta,
  String? telefono,
  bool casa = false,
}) async {
  await LocalDb.instance.upsertMirror('clientes', id, {
    'id': id,
    'nombre': nombre,
    'estado': 'activo',
    'pagado_hasta': pagadoHasta,
    if (telefono != null) 'telefono': telefono,
    if (casa) 'cuenta_casa': 1,
  }, 1);
}

Future<void> _montarFicha(WidgetTester tester, int id) async {
  jornadaViewport(tester);
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(fontFamily: 'Roboto'),
    home: FichaScreen(clienteId: id),
  ));
  await jornadaDrenar(tester, vueltas: 10);
  await jornadaDescartarDialogos(tester);
  await jornadaDrenar(tester, vueltas: 6);
}

Future<void> _montarDirectorio(WidgetTester tester) async {
  jornadaViewport(tester);
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(fontFamily: 'Roboto'),
    home: const BuscarScreen(),
  ));
  await jornadaDrenar(tester, vueltas: 10);
  await jornadaDescartarDialogos(tester);
  await jornadaDrenar(tester, vueltas: 6);
}

/// La fila del Directorio que pinta a ESE cliente.
Finder _filaDe(String nombre) => find.ancestor(
    of: find.text(nombre), matching: find.byType(FilaCliente));

Finder _botonCobroDe(String nombre) => find.descendant(
    of: _filaDe(nombre), matching: find.byType(BotonCobroRapidoFila));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('CAMPO-G5 · ficha del vencido', () {
    testWidgets(
        'el primario es «Cobrar» y abre el diálogo COMPLETO '
        '(pregunta de vencido y Paso 1 con método elegible); '
        '«Renovar» sigue como secundario', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _sembrarCliente(501, 'Vencida Cobro Completo',
          pagadoHasta: _isoDentroDe(-8), telefono: '58112233');
      await _montarFicha(tester, 501);
      await jornadaEsperar(tester, find.text('Cobrar'));

      // La barra fija: primario «Cobrar» (BotonPrimario) y la
      // renovación rápida presente como BotonSecundario.
      expect(find.widgetWithText(BotonPrimario, 'Cobrar'),
          findsOneWidget,
          reason: 'el primario de la ficha vencida es Cobrar');
      expect(find.widgetWithText(BotonSecundario, 'Renovar'),
          findsOneWidget,
          reason: 'la renovación rápida no se pierde: queda '
              'como acción secundaria junto al primario');

      // Tocar «Cobrar» abre el diálogo completo: primero la
      // pregunta del vencido (el atajo de renovar NUNCA la
      // muestra: va directo al Preview).
      await tester.tap(find.widgetWithText(BotonPrimario, 'Cobrar'));
      await jornadaEsperar(tester, find.text('Cliente vencido'));
      expect(find.text('No, dejó de venir'), findsOneWidget);
      await tester.tap(find.text('No, dejó de venir'));
      // Paso 1 del diálogo completo: la hoja «Pago — …» con
      // el panel de Período y el monto tecleable — y el
      // método Transferencia alcanzable (el atajo era solo
      // efectivo).
      await jornadaEsperar(
          tester, find.text('Pago — Vencida Cobro Completo'));
      expect(find.text('Período:'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Transferencia'), 120,
          scrollable: find.byType(Scrollable).last);
      expect(find.text('Transferencia'), findsOneWidget,
          reason: 'al vencido también se le puede cobrar por '
              'transferencia desde su ficha');
      await jornadaDescartarDialogos(tester);
      await jornadaDrenar(tester, vueltas: 6);
    });

    testWidgets(
        'el secundario «Renovar» conserva su flujo: directo al '
        'Preview del cobro, sin diálogo', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _sembrarCliente(502, 'Vencida Renovar Rapido',
          pagadoHasta: _isoDentroDe(-3), telefono: '58112234');
      await _montarFicha(tester, 502);
      await jornadaEsperar(tester, find.text('Renovar'));

      await tester.tap(find.widgetWithText(BotonSecundario, 'Renovar'));
      // El atajo salta el diálogo y cae en el Preview con su
      // botón de confirmar (mismo cierre que todo cobro).
      await jornadaEsperar(tester, find.text('Confirmar cobro'));
      expect(find.text('Pago — Vencida Renovar Rapido'), findsNothing,
          reason: 'la renovación rápida no abre el diálogo '
              'completo: su flujo queda intacto');
      await jornadaDescartarDialogos(tester);
      await jornadaDrenar(tester, vueltas: 6);
    });

    testWidgets(
        'cliente al día: primario «Cobrar» y SIN «Renovar» '
        '(la renovación rápida solo se ofrece al vencido, '
        'como siempre)', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _sembrarCliente(503, 'Al Dia Sin Renovar',
          pagadoHasta: _isoDentroDe(30), telefono: '58112235');
      await _montarFicha(tester, 503);
      await jornadaEsperar(tester, find.text('Cobrar'));
      expect(find.widgetWithText(BotonPrimario, 'Cobrar'),
          findsOneWidget);
      expect(find.text('Renovar'), findsNothing);
    });

    testWidgets(
        'Cuenta a la Casa: la barra no ofrece ni «Cobrar» ni '
        '«Renovar» (guarda de la vía nueva)', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _sembrarCliente(504, 'Casa Sin Cobro',
          pagadoHasta: null, casa: true);
      await _montarFicha(tester, 504);
      await jornadaEsperar(
          tester, find.text('Cuenta a la Casa — no cobra mensualidad'));
      expect(find.widgetWithText(BotonPrimario, 'Cobrar'), findsNothing);
      expect(find.text('Renovar'), findsNothing);
    });
  });

  group('CAMPO-G6 · Directorio del pilar Clientes', () {
    testWidgets(
        'botón circular de cobro por fila: también al día y '
        'al vencido sin teléfono; su toque abre el cobro de '
        'ESE cliente', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _sembrarCliente(601, 'Directorio Al Dia',
          pagadoHasta: _isoDentroDe(30), telefono: '58223344');
      await _sembrarCliente(602, 'Directorio Vencido Sin Telefono',
          pagadoHasta: _isoDentroDe(-5));
      await _montarDirectorio(tester);

      await tester.enterText(
          find.byType(TextField).first, 'Directorio');
      await jornadaDrenar(tester, vueltas: 8);
      await jornadaEsperar(tester, find.text('Directorio Al Dia'));
      await jornadaEsperar(
          tester, find.text('Directorio Vencido Sin Telefono'));

      // Al día: hoy la fila no lleva NINGUNA acción de cobro.
      expect(_botonCobroDe('Directorio Al Dia'), findsOneWidget,
          reason: 'el cliente al día también cobra desde su '
              'fila del listado general');
      // Vencido sin teléfono: su «Cobrar» quedaba tapado tras
      // el botón ⋮ del trailing.
      expect(_botonCobroDe('Directorio Vencido Sin Telefono'),
          findsOneWidget,
          reason: 'el vencido sin teléfono ya no pierde el '
              'botón tras el menú');

      // El toque abre el flujo completo de ESE cliente (la
      // hoja del diálogo lleva su nombre).
      await tester.tap(_botonCobroDe('Directorio Al Dia'));
      await jornadaEsperar(
          tester, find.text('Pago — Directorio Al Dia'));
      await jornadaDescartarDialogos(tester);
      await jornadaDrenar(tester, vueltas: 6);
    });

    testWidgets(
        'Cuenta a la Casa: su fila NO lleva botón de cobro '
        '(guarda de la vía nueva)', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _sembrarCliente(603, 'Directorio Casa',
          pagadoHasta: null, casa: true);
      await _montarDirectorio(tester);
      await tester.enterText(
          find.byType(TextField).first, 'Directorio Casa');
      await jornadaDrenar(tester, vueltas: 8);
      await jornadaEsperar(tester, find.text('Directorio Casa'));
      expect(_botonCobroDe('Directorio Casa'), findsNothing,
          reason: 'a la Casa no se le ofrece cobrar, como en '
              'las demás vías');
    });
  });
}
