/// DIN-A-01 (1.48) — el diálogo de recogida abre en la
/// moneda con saldo y el flujo del roster refresca el
/// pendiente CUP tras elegir entrenador.
///
/// Qué fija:
/// - PURO: monedaInicialRecogida — USD solo si CUP = 0 y
///   USD > 0; en cualquier otro caso CUP (la moneda con
///   saldo manda; sin saldo en ninguna, CUP de siempre).
/// - Widget: el diálogo con monedaInicial USD abre con el
///   selector en USD, enseña el pendiente USD y prellena
///   SU monto (no el CUP); sin monedaInicial abre en CUP
///   como siempre.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/recogida.dart';

void main() {
  group('monedaInicialRecogida (DIN-A-01)', () {
    test('solo-USD abre en USD', () {
      expect(
          monedaInicialRecogida(pendienteCup: 0, pendienteUsd: 50),
          'USD');
    });
    test('con saldo CUP abre en CUP aunque también haya USD', () {
      expect(
          monedaInicialRecogida(pendienteCup: 100, pendienteUsd: 50),
          'CUP');
    });
    test('sin saldo en ninguna abre en CUP', () {
      expect(monedaInicialRecogida(pendienteCup: 0, pendienteUsd: 0),
          'CUP');
    });
    test('CUP negativo (neteo) con USD positivo abre en USD', () {
      expect(
          monedaInicialRecogida(pendienteCup: -10, pendienteUsd: 5),
          'USD');
    });
  });

  group('DialogoRegistrarRecogida con monedaInicial', () {
    Future<void> bombear(WidgetTester tester,
        {required String monedaInicial}) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showDialog<String>(
                context: ctx,
                builder: (_) => DialogoRegistrarRecogida(
                  nombre: 'Gabriel',
                  pendiente: 0,
                  pendienteUsd: 50,
                  monedaInicial: monedaInicial,
                ),
              ),
              child: const Text('abrir'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
    }

    testWidgets('abre en USD: pendiente y prellenado USD',
        (tester) async {
      await bombear(tester, monedaInicial: 'USD');
      expect(find.text('Pendiente visible: 50 USD'), findsOneWidget);
      expect(find.text('Monto recogido (USD)'), findsOneWidget);
      final campo = tester.widget<TextField>(
          find.byType(TextField).first);
      expect(campo.controller?.text, '50');
    });

    testWidgets('sin moneda USD abre en CUP como siempre',
        (tester) async {
      await bombear(tester, monedaInicial: 'CUP');
      expect(find.text('Pendiente visible: 0 CUP'), findsOneWidget);
      expect(find.text('Monto recogido (CUP)'), findsOneWidget);
    });
  });
}
