import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/ayuda.dart';

void main() {
  group('P-GES-72 · Ayuda con reglas vigentes', () {
    Future<void> buscar(WidgetTester t, String q) async {
      await t.enterText(find.byType(TextField).first, q);
      await t.pump(const Duration(milliseconds: 300));
    }

    testWidgets('precios 2026-12-01 y Cobrar como primario',
        (t) async {
      await t.pumpWidget(
          const MaterialApp(home: AyudaScreen(soloLecturaParaTest: false)));
      await t.pump(const Duration(milliseconds: 300));
      await buscar(t, 'precios vigentes');
      expect(find.text('Precios vigentes'), findsOneWidget);
      expect(find.textContaining('4.000 CUP en efectivo'), findsWidgets);
      expect(find.textContaining('SIEMPRE abre en 3.000'), findsWidgets);
      await buscar(t, 'cobrar una mensualidad');
      expect(find.textContaining('el botón principal es "Cobrar"'),
          findsWidgets);
    });

    testWidgets('solo lectura no recibe instrucciones de operar',
        (t) async {
      await t.pumpWidget(
          const MaterialApp(home: AyudaScreen(soloLecturaParaTest: true)));
      await t.pump(const Duration(milliseconds: 300));
      // Con una búsqueda activa la lista se acorta y la
      // sección de rol queda arriba, construida y visible.
      await buscar(t, 'precios vigentes');
      expect(find.text('Tu cuenta es de solo lectura'), findsOneWidget);
      await buscar(t, 'cobrar una mensualidad');
      expect(find.text('Cobrar una mensualidad'), findsNothing);
    });
  });
}
