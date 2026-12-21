// ============================================================
// ACT-153 A-10 — lote de nits verificados de la auditoría
// 1.52 (§3 A-10), los de comportamiento observable:
//
// - El corpus de búsqueda ya no incluye la cifra «0» de la
//   moneda inactiva: buscar «0» no casa con toda fila con
//   importe.
// - La cantidad de la ficha de venta sale del match
//   ANCLADO: «Max100 x2» enseña «Cantidad: 2», no 100.
// - El conteo en vivo de la hoja de filtros aplica la
//   búsqueda vigente (predicado compartido): su cifra casa
//   con el resultado al aplicar.
//
// (La marca _colaParcial tras la guarda de generación, el
// día vacío en rango y la comparación de ruta por instante
// comparable son estructurales/condicionales: van en el
// código con su comentario, sin test de pantalla propio.)
// ============================================================
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/actividad.dart';

import 'jornada_ayudas.dart';

Map<String, dynamic> _fila(String hoy, String hora, String accion,
        String detalle, double cup,
        {int fiado = 0}) =>
    {
      'ts': '${hoy}T$hora-05:00',
      'captura_ts': '${hoy}T$hora-05:00',
      'actor': 'Duany',
      'rol': '',
      'accion': accion,
      'detalle': detalle,
      'cliente_id': 7,
      'monto_cup': cup,
      'monto_usd': 0.0,
      'es_fiado': fiado,
    };

Future<void> _montar(
    WidgetTester tester, List<Map<String, dynamic>> filas) async {
  await tester.runAsync(() async {
    await LocalDb.instance.upsertMirror('clientes', 7, {
      'id': 7,
      'nombre': 'Cliente Siete',
      'estado': 'activo',
    }, 1);
    await LocalDb.instance
        .setMeta('sync_estado_actividad', jsonEncode(filas));
  });
  jornadaViewport(tester);
  await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
  await jornadaDrenar(tester, vueltas: 10);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'A-10 · buscar «0» no casa con una fila cuyo único '
      '«0» era la moneda inactiva', (tester) async {
    final hoy = hoyHabanaIso();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    // Hora 11:11 y monto 4555: ningún texto visible de la
    // fila trae un «0» (ni la hora, ni la cifra, ni el
    // detalle limpio). Antes, el corpus sumaba el «0» del
    // USD inactivo y la fila casaba.
    await _montar(tester, [
      _fila(hoy, '11:11:11', 'pago_mensualidad',
          'Cliente Siete — 4555 CUP (mensual, efectivo)', 4555),
    ]);
    await jornadaEsperar(tester, find.textContaining('4.555'));
    await tester.enterText(find.byType(TextField).first, '0');
    await tester.pump(const Duration(milliseconds: 300));
    await jornadaDrenar(tester, vueltas: 6);
    expect(find.textContaining('Sin resultados para'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'A-10 · la ficha de «Max100 x2» enseña Cantidad: 2',
      (tester) async {
    final hoy = hoyHabanaIso();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _montar(tester, [
      _fila(hoy, '09:00:00', 'venta_suplemento',
          'Max100 x2 — 4555 CUP', 4555),
    ]);
    await jornadaEsperar(tester, find.textContaining('Max100'));
    await tester.tap(find.textContaining('Max100').first);
    await tester.pumpAndSettle();
    expect(find.text('Cantidad: 2'), findsOneWidget);
    expect(find.text('Cantidad: 100'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'A-10 · el conteo de la hoja aplica la búsqueda '
      'vigente', (tester) async {
    final hoy = hoyHabanaIso();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _montar(tester, [
      _fila(hoy, '09:00:00', 'pago_mensualidad',
          'Cliente Siete — 4000 CUP (mensual, efectivo)', 4000),
      _fila(hoy, '10:00:00', 'pago_mensualidad',
          'Cliente Siete — 4000 CUP (mensual, efectivo)', 4000),
      _fila(hoy, '11:00:00', 'venta_suplemento',
          'Whey x1 — 3000 CUP', 3000),
    ]);
    await jornadaEsperar(tester, find.textContaining('Whey'));
    // La búsqueda deja UNA fila (la venta).
    await tester.enterText(find.byType(TextField).first, 'Whey');
    await tester.pump(const Duration(milliseconds: 300));
    await jornadaDrenar(tester, vueltas: 6);
    // La hoja cuenta con la búsqueda aplicada: 1, no 3.
    await tester.tap(find.byTooltip('Filtros'));
    await tester.pumpAndSettle();
    final conteo = tester.widget<Text>(
        find.byKey(const ValueKey('hoja-filtros-conteo')));
    expect(conteo.data, contains('1 acciones con estos filtros'));
    expect(tester.takeException(), isNull);
  });
}
