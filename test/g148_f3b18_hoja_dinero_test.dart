/// F3B-18 (1.48): hoja de dinero única — el resumen vivo
/// de tres columnas presenta las cifras que el llamador
/// ya calculó (sin fórmulas propias) y el roster de
/// recogida dice su conteo «recogidos/total».
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/hoja_dinero.dart';
import 'package:ironbody_gym/ui/recogida.dart';

void main() {
  group('F3B-18 · ResumenDineroTresColumnas', () {
    testWidgets('pinta esperado, entregado y lo que queda', (t) async {
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: ResumenDineroTresColumnas(
            esperado: 10000,
            entregado: 4000,
            queda: 6000,
            moneda: 'CUP',
          ),
        ),
      ));
      expect(find.text('10.000 CUP'), findsWidgets);
      expect(find.text('4.000 CUP'), findsOneWidget);
      expect(find.text('6.000 CUP'), findsOneWidget);
      expect(find.text('Queda'), findsOneWidget);
    });

    testWidgets('sin resto dice «Completo», no un cero protagonista',
        (t) async {
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: ResumenDineroTresColumnas(
            esperado: 5000,
            entregado: 5000,
            queda: 0,
            moneda: 'CUP',
          ),
        ),
      ));
      expect(find.text('Completo'), findsOneWidget);
    });
  });

  group('F3B-18 · resumenRosterRecogida', () {
    test('cuenta pendientes, recogidos sin aplicar y total', () {
      expect(
        resumenRosterRecogida(
            total: 5, conPendiente: 2, conRecogidoSinAplicar: 1),
        '2 con pendiente · 1 ya recogido sin aplicar · 5 en total',
      );
      expect(
        resumenRosterRecogida(
            total: 3, conPendiente: 3, conRecogidoSinAplicar: 0),
        '3 con pendiente · 3 en total',
      );
    });
  });
}
