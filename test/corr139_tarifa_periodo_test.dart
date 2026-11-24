/// Carril corr139-tienda · Nº18 (G2-03): el formulario de
/// tarifa especial abre en el periodo de la tarjeta tocada y
/// precarga ESA tarifa — antes siempre abría en 'mensual' y
/// guardar sobrescribía la mensual.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/tarifas_especiales.dart';

import 'jornada_ayudas.dart';

Future<void> _sembrarTarifa(
  String id, {
  required String periodo,
  required String nombre,
  required int monto,
  required int seq,
}) async {
  final db = await LocalDb.instance.db;
  await db.execute(
      'CREATE TABLE IF NOT EXISTS espejo_tarifas_especiales '
      '(id TEXT PRIMARY KEY, data TEXT NOT NULL, '
      'sync_seq INTEGER NOT NULL)');
  await db.insert('espejo_tarifas_especiales', {
    'id': id,
    'data': jsonEncode({
      'cliente_id': 7,
      'nombre': nombre,
      'periodo': periodo,
      'monto_efectivo': monto,
      'monto_transferencia': null,
      'vigente_desde': '2026-11-01',
      'vigente_hasta': null,
      'motivo': 'pacto',
      'otorgado_por': null,
      'activa': 1,
      'historial': '[]',
      'creada_ts': '2026-11-01T10:00:00-04:00',
      'actualizada_ts': '2026-11-01T10:00:00-04:00',
    }),
    'sync_seq': seq,
  });
}

Widget _lanzador({String periodo = 'mensual'}) => MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              onPressed: () => mostrarModalTarifaEspecial(ctx,
                  clienteId: 7,
                  clienteNombre: 'Ana Prueba',
                  periodo: periodo),
              child: const Text('abrir tarifa'),
            ),
          ),
        ),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('abrir por la tarjeta SEMANAL precarga la tarifa '
      'semanal, no la mensual', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await _sembrarTarifa('m1',
          periodo: 'mensual', nombre: 'Mensual Ana', monto: 1000, seq: 1);
      await _sembrarTarifa('s1',
          periodo: 'semanal', nombre: 'Semanal Ana', monto: 300, seq: 2);
    });
    jornadaViewport(tester);
    await tester.pumpWidget(_lanzador(periodo: 'semanal'));
    await tester.tap(find.text('abrir tarifa'));
    await jornadaDrenar(tester, vueltas: 10);
    await jornadaEsperar(tester, find.text('Editar tarifa especial'));
    expect(find.text('Editar tarifa especial'), findsOneWidget);
    expect(find.text('Semanal Ana'), findsOneWidget,
        reason: 'el nombre precargado es el de la tarifa semanal');
    expect(find.text('Mensual Ana'), findsNothing,
        reason: 'la mensual NO se precarga al abrir la semanal');
    expect(find.text('300'), findsOneWidget,
        reason: 'el monto precargado es el semanal (300), no '
            'el mensual (1000)');
    expect(find.text('Semanal'), findsOneWidget,
        reason: 'el selector de periodo abre en Semanal');
    expect(tester.takeException(), isNull);
  });

  testWidgets('sin periodo pedido, abre en mensual como '
      'siempre (compatibilidad con la ficha)', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await _sembrarTarifa('m1',
          periodo: 'mensual', nombre: 'Mensual Ana', monto: 1000, seq: 1);
      await _sembrarTarifa('s1',
          periodo: 'semanal', nombre: 'Semanal Ana', monto: 300, seq: 2);
    });
    jornadaViewport(tester);
    await tester.pumpWidget(_lanzador());
    await tester.tap(find.text('abrir tarifa'));
    await jornadaDrenar(tester, vueltas: 10);
    await jornadaEsperar(tester, find.text('Mensual Ana'));
    expect(find.text('Mensual Ana'), findsOneWidget);
    expect(find.text('Semanal Ana'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
