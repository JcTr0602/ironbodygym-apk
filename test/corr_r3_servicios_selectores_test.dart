/// Corrección ronda 3 (Neon · gestion-tipo-sis) — Servicios:
/// la cesión ADJ-SISG-06 envolvió los rótulos «A nombre
/// de:» y «Efectivo lo entrega:» en Flexible(flex: 1)
/// junto al Expanded(flex: 1) del selector, y RenderFlex
/// reparte el espacio libre por factor ANTES de medir:
/// el selector quedaba condenado al 50 % de la fila y el
/// sobrante del rótulo quedaba vacío a la derecha.
///
/// La fila de la casa (_FilaRotuloSelector) devuelve el
/// reparto correcto: rótulo a su ancho natural con tope
/// del 45 % (cede con elipsis solo si la escala lo exige,
/// contrato B-4) y el selector con todo el resto.
///
/// Este test abre el diálogo de venta simple con el botón
/// real «Dosis» y MIDE: en cada fila, rótulo + hueco +
/// selector llenan la fila entera (sin el vacío del 50/50)
/// y el selector supera la mitad del espacio libre.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/servicios.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'R3-S1 · los selectores de rol ya no viven al 50 %: '
      'la fila se llena entera', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    const tidTitular = 111222333;
    await tester.runAsync(() async {
      // Titular de nombre compuesto LARGO (el caso B-4) y
      // su pomo: la venta nace «a nombre de» él.
      await LocalDb.instance.setMeta(
          'usuarios_apk',
          jsonEncode([
            {
              'telegram_id': tidTitular,
              'nombre': 'Gabriel Alejandro Fernández Domínguez',
            }
          ]));
      await LocalDb.instance.upsertMirror('suplementos', 1, {
        'id': 1,
        'nombre': 'Proteína Suero X',
      }, 1);
      await LocalDb.instance.upsertMirror('servicio_pomos', 10, {
        'id': 10,
        'suplemento_id': 1,
        'titular_telegram_id': tidTitular,
        'es_principal': 0,
        'dosis_asignadas': 40,
        'dosis_repartidas': 0,
        'activo': 1,
      }, 1);
    });
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const ServiciosScreen(),
    ));
    // La zona Vender pinta su botón «Dosis» tras la carga.
    var vendible = false;
    for (var i = 0; i < 40 && !vendible; i++) {
      await jornadaDrenar(tester, vueltas: 2);
      vendible = find.text('Dosis').evaluate().isNotEmpty;
    }
    if (!vendible) {
      try {
        await tester.scrollUntilVisible(find.text('Dosis'), 120,
            maxScrolls: 15);
        vendible = true;
      } catch (_) {}
    }
    expect(vendible, isTrue,
        reason: 'la zona Vender pintó el botón «Dosis»');
    // La pantalla sola puede traer excepciones previas
    // ajenas a este corte: se drenan para juzgar el diálogo.
    while (tester.takeException() != null) {}

    await tester.tap(find.text('Dosis'));
    var abierto = false;
    for (var i = 0; i < 30 && !abierto; i++) {
      await jornadaDrenar(tester, vueltas: 2);
      abierto =
          find.byType(SelectorIron<int?>).evaluate().isNotEmpty;
    }
    expect(abierto, isTrue,
        reason: 'el diálogo de venta simple se abrió');
    expect(find.text('A nombre de:'), findsOneWidget);
    expect(find.text('Efectivo lo entrega:'), findsOneWidget);

    for (final rotulo in ['A nombre de:', 'Efectivo lo entrega:']) {
      final fila = find.ancestor(
          of: find.text(rotulo), matching: find.byType(Row));
      final selector = find.descendant(
          of: fila, matching: find.byType(SelectorIron<int?>));
      expect(selector, findsOneWidget,
          reason: 'la fila de «$rotulo» lleva su selector');
      final anchoFila = tester.getSize(fila).width;
      final anchoRotulo = tester.getSize(find.text(rotulo)).width;
      final anchoSelector = tester.getSize(selector).width;
      // Sin hueco: rótulo + 8 + selector llenan la fila
      // (con el 50/50 sobraba el espacio no usado del
      // rótulo, vacío a la derecha del selector).
      expect(anchoRotulo + 8 + anchoSelector,
          greaterThanOrEqualTo(anchoFila - 2),
          reason: '«$rotulo»: la fila se llena entera '
              '(rótulo $anchoRotulo + selector $anchoSelector '
              'en fila de $anchoFila)');
      // El selector supera el antiguo tope: la mitad del
      // espacio libre de la fila.
      expect(anchoSelector, greaterThan((anchoFila - 8) / 2),
          reason: '«$rotulo»: el selector ($anchoSelector) '
              'supera el 50 % del espacio libre '
              '(${(anchoFila - 8) / 2})');
      // Y el rótulo conserva su tope de cesión (B-4).
      expect(anchoRotulo, lessThanOrEqualTo(anchoFila * 0.45 + 1),
          reason: '«$rotulo»: el rótulo cede al 45 % de la fila');
    }

    // El diálogo no añade desbordes con las filas nuevas.
    final excepciones = <String>[];
    var e = tester.takeException();
    while (e != null) {
      excepciones.add('$e');
      e = tester.takeException();
    }
    expect(
        excepciones.where((x) => x.contains('overflowed')).toList(),
        isEmpty,
        reason: 'sin desbordes en el diálogo: $excepciones');
  });
}
