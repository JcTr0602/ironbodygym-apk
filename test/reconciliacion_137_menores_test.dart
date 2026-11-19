// Reconciliación 1.37 — piezas menores construidas en la
// reconciliación: 137-09 (la diferencia de liquidación no
// cuenta el arrastre normal) y HOME-C1/C2 de la bandeja
// «Por Decidir» (el fallo de arqueos es contenido también
// en embebida; el indicador «Verificando bandejas…» se
// pinta también en embebida).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/diferencias_caja.dart';
import 'package:ironbody_gym/ui/por_decidir.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _envolver(BandejaPorDecidir b) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: b)),
    );

BandejaPorDecidir _bandeja({
  bool embebida = false,
  int incidencias = 0,
  Future<ConteosRemotosPorDecidir> Function()? remotas,
  Future<List<Map<String, dynamic>>> Function()? arqueos,
  ValueChanged<bool>? alCambiarContenido,
}) {
  return BandejaPorDecidir(
    incidencias: incidencias,
    rellenos: 0,
    adelantos: 0,
    onIr: (_) {},
    embebida: embebida,
    alCambiarContenido: alCambiarContenido,
    cargarRemotas: remotas ??
        () async => const ConteosRemotosPorDecidir(
            vales: 0, plus: 0, comunidad: 0, solicitudes: 0),
    cargarCongelaciones: () async => (ok: true, pendientes: 0),
    cargarArqueos: arqueos ?? () async => const [],
    cargarCatalogo: () async => 0,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('137-09 · diferenciaDeLiquidacion sin el arrastre', () {
    test('arrastre completo: no hay diferencia', () {
      expect(
          diferenciaDeLiquidacion({
            'monto_esperado': 2000,
            'monto_entregado': 1500,
            'saldo_arrastre': 500,
          }),
          0);
    });

    test('arrastre parcial: la diferencia es solo el resto', () {
      expect(
          diferenciaDeLiquidacion({
            'monto_esperado': 2000,
            'monto_entregado': 1500,
            'saldo_arrastre': 300,
          }),
          200);
    });

    test('sin arrastre: el comportamiento de siempre', () {
      expect(
          diferenciaDeLiquidacion(
              {'monto_esperado': 2000, 'monto_entregado': 1500}),
          500);
    });
  });

  testWidgets(
      'HOME-C1 · embebida: el fallo de lectura de arqueos ES '
      'contenido y su fila de error se pinta', (tester) async {
    final reportes = <bool>[];
    await tester.pumpWidget(_envolver(_bandeja(
      embebida: true,
      arqueos: () async => throw StateError('lectura rota'),
      alCambiarContenido: reportes.add,
    )));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
        find.text('Arqueos: no se pudo leer el pendiente de arqueo.'),
        findsOneWidget);
    expect(reportes, contains(true));
  });

  testWidgets(
      'HOME-C2 · embebida: «Verificando bandejas…» se pinta '
      'mientras la verificación remota corre', (tester) async {
    final completer = Completer<ConteosRemotosPorDecidir>();
    await tester.pumpWidget(_envolver(_bandeja(
      embebida: true,
      incidencias: 1,
      remotas: () => completer.future,
    )));
    await tester.pump();
    expect(find.text('Verificando bandejas…'), findsOneWidget);
    completer.complete(const ConteosRemotosPorDecidir(
        vales: 0, plus: 0, comunidad: 0, solicitudes: 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Verificando bandejas…'), findsNothing);
  });
}
