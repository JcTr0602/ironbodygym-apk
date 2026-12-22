// 1.50 B2b-11: un solo diálogo de medición para Medidas
// y Progreso; Progreso absorbe las 7 series y la tarjeta
// de Medidas queda en resumen+puerta.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/dialogo_medicion.dart';

void main() {
  test('los dos diálogos viejos murieron; ambos flujos usan el unificado',
      () {
    final med = File('lib/ui/medidas_cliente.dart').readAsStringSync();
    final pro = File('lib/ui/pestana_progreso.dart').readAsStringSync();
    expect(med, isNot(contains('_DialogoRegistrarMedida')));
    expect(pro, isNot(contains('class _DialogoMedicion')));
    expect(med, contains('DialogoMedicionUnificado('));
    expect(pro, contains('DialogoMedicionUnificado('));
    expect(pro, contains('exigePeso: exigePesoEste,'));
  });

  test('Progreso grafica también pecho, cadera y grasa', () {
    final pro = File('lib/ui/pestana_progreso.dart').readAsStringSync();
    expect(pro, contains("id: 'pecho'"));
    expect(pro, contains("id: 'cadera'"));
    expect(pro, contains("id: 'grasa'"));
  });

  test('la tarjeta de Medidas ya no grafica ni lista historial', () {
    final med = File('lib/ui/medidas_cliente.dart').readAsStringSync();
    expect(med, isNot(contains('GraficoMetricaGestion(')));
    expect(med, contains("Text('Ver progreso completo'"));
    expect(med, contains('_ultimaDestacada()'));
  });

  testWidgets('el diálogo unificado exige el peso cuando el flujo lo pide',
      (tester) async {
    ResultadoDialogoMedicion? res;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async {
              res = await showDialog<ResultadoDialogoMedicion>(
                context: ctx,
                builder: (_) => const DialogoMedicionUnificado(
                  titulo: 'Nueva medición',
                  campos: ['peso_kg', 'cintura_cm'],
                  exigePeso: true,
                  conNotas: true,
                ),
              );
            },
            child: const Text('abrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    // Sin peso: error en línea y el diálogo sigue abierto.
    expect(find.textContaining('El peso es requerido'), findsOneWidget);
    expect(res, isNull);
    await tester.enterText(find.byType(TextField).first, '80,5');
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    expect(res, isNotNull);
    expect(res!.medidas['peso_kg'], 80.5);
  });
}
