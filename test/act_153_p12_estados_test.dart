// ============================================================
// ACT-153 P-12 — estados de pantalla adaptados: esqueleto
// con la anatomía nueva y vacíos que nombran al chip
// rápido.
//
// - Cargando sin datos: el esqueleto local de Actividad
//   (avatar 40 + barras), no SkeletonLista genérico.
// - Vacío por chip: la base tiene filas, el chip las deja
//   en cero → el vacío nombra la causa («No hay fiados en
//   este periodo.») y su acción retira el chip.
// ============================================================
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/actividad.dart';
import 'package:ironbody_gym/ui/skeleton.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'P-12 · cargando sin datos enseña el esqueleto de '
      'Actividad, no el genérico', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
    // El primer frame es la carga inicial sin datos.
    await tester.pump();
    expect(find.byType(BloqueEsqueleto), findsWidgets);
    expect(find.byType(SkeletonLista), findsNothing);
    await jornadaDrenar(tester, vueltas: 10);
  });

  testWidgets(
      'P-12 · el vacío por chip nombra la causa y su '
      'acción retira el chip', (tester) async {
    final hoy = hoyHabanaIso();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('clientes', 7, {
        'id': 7,
        'nombre': 'Cliente Siete',
        'estado': 'activo',
      }, 1);
      await LocalDb.instance.setMeta(
          'sync_estado_actividad',
          jsonEncode([
            _fila(hoy, '09:00:00', 'pago_mensualidad',
                'Cliente Siete — 4000 CUP (mensual, efectivo)',
                4000),
            _fila(hoy, '11:00:00', 'venta_suplemento',
                'Whey x1 — 3000 CUP (fiado)', 3000,
                fiado: 1),
          ]));
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
    await jornadaDrenar(tester, vueltas: 10);
    await jornadaEsperar(tester, find.text('Fiados'));
    // Seleccionar Fiados: se ve la venta fiada.
    await tester.tap(find.text('Fiados'));
    await tester.pumpAndSettle();
    expect(find.text('Fiado 3.000 CUP'), findsWidgets);
    // La búsqueda deja la base solo con el pago en
    // efectivo: el chip Fiados (seleccionado, ahora en
    // cero) deja la lista vacía — vacío POR EL CHIP.
    await tester.enterText(find.byType(TextField).first, 'efectivo');
    await tester.pump(const Duration(milliseconds: 300));
    await jornadaDrenar(tester, vueltas: 6);
    expect(find.text('Nada con estos filtros'), findsOneWidget);
    expect(find.text('No hay fiados en este periodo.'),
        findsOneWidget);
    // La acción retira el chip (conserva la búsqueda): la
    // lista vuelve con el pago en efectivo.
    await tester.tap(find.text('Borrar filtros'));
    await tester.pumpAndSettle();
    expect(find.text('Efectivo +4.000 CUP'), findsWidgets);
    expect(find.text('No hay fiados en este periodo.'),
        findsNothing);
    expect(tester.takeException(), isNull);
  });
}
