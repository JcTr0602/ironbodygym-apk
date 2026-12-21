// ============================================================
// ACT-153 P-08 + A-06 — el Resumen reordenado y la guarda
// de cobertura parcial de la comparativa.
//
// P-08: cobertura PRIMERO (la nota vieja del final
// desaparece), conteo con «con problema», Total
// protagonista, Por método ANTES que Por categoría, fiado
// sin «+».
// A-06: con el historial cubriendo solo PARTE del periodo
// anterior, la comparativa es nota de cobertura, nunca un
// porcentaje inventado.
// ============================================================
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/actividad.dart';

import 'jornada_ayudas.dart';

Map<String, dynamic> _fila(String ts, String accion, String detalle,
        {double cup = 0, double usd = 0, int fiado = 0}) =>
    {
      'ts': ts,
      'captura_ts': ts,
      'actor': 'Duany',
      'rol': '',
      'accion': accion,
      'detalle': detalle,
      'cliente_id': 7,
      'monto_cup': cup,
      'monto_usd': usd,
      'es_fiado': fiado,
    };

Future<void> _base(WidgetTester tester) async {
  await tester.runAsync(() async {
    await LocalDb.instance.upsertMirror('clientes', 7, {
      'id': 7,
      'nombre': 'Cliente Siete',
      'estado': 'activo',
    }, 1);
  });
}

Future<void> _montar(WidgetTester tester) async {
  jornadaViewport(tester);
  await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
  await jornadaDrenar(tester, vueltas: 10);
}

Future<void> _abrirResumen(WidgetTester tester) async {
  final bloque = find.textContaining('Total cobrado');
  expect(bloque, findsWidgets);
  await tester.ensureVisible(bloque.first);
  await tester.pumpAndSettle();
  await tester.tap(bloque.first);
  await tester.pumpAndSettle();
  expect(find.textContaining('Resumen ·'), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'P-08 · cobertura primero, Por método antes que Por '
      'categoría, fiado sin «+»', (tester) async {
    final hoy = hoyHabanaIso();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _base(tester);
    await tester.runAsync(() async {
      final filas = <Map<String, dynamic>>[
        for (var i = 0; i < 500; i++)
          _fila(
              '${hoy}T09:${(i % 60).toString().padLeft(2, '0')}:00-05:00',
              'pago_mensualidad',
              'Cliente Siete — 100 CUP (mensual, efectivo)',
              cup: 100),
        _fila('${hoy}T11:00:00-05:00', 'venta_suplemento',
            'Whey x1 — 3000 CUP (fiado)',
            cup: 3000, fiado: 1),
      ];
      await LocalDb.instance
          .setMeta('sync_estado_actividad', jsonEncode(filas));
    });
    await _montar(tester);
    await jornadaEsperar(tester, find.textContaining('Total cobrado'));
    await _abrirResumen(tester);
    // Todo lo del Resumen se busca DENTRO de la hoja (la
    // cabecera de la pantalla, detrás, enseña cifras
    // homónimas).
    final hoja = find.byType(BottomSheet);
    Finder enHoja(Finder f) => find.descendant(of: hoja, matching: f);
    // Cobertura primero y SIN la nota vieja del final.
    expect(enHoja(find.textContaining('Datos locales desde el')),
        findsOneWidget);
    expect(enHoja(find.textContaining('Calculado sobre las últimas')),
        findsNothing);
    final yCobertura = tester
        .getTopLeft(enHoja(find.textContaining('Datos locales desde el')))
        .dy;
    final yTotal =
        tester.getTopLeft(enHoja(find.text('+50.000 CUP')).first).dy;
    expect(yCobertura, lessThan(yTotal),
        reason: 'la cobertura abre el Resumen');
    // Total protagonista (el fiado NO suma al cobrado; la
    // misma cifra se repite en la fila de Efectivo de Por
    // método, que es toda la entrada).
    expect(enHoja(find.text('+50.000 CUP')), findsWidgets);
    // Por método antes que Por categoría.
    expect(enHoja(find.text('Por método')), findsOneWidget);
    expect(enHoja(find.text('Por categoría')), findsOneWidget);
    expect(tester.getTopLeft(enHoja(find.text('Por método'))).dy,
        lessThan(
            tester.getTopLeft(enHoja(find.text('Por categoría'))).dy));
    // El fiado sin «+»: su cifra es «3.000 CUP» a secas.
    expect(enHoja(find.text('+3.000 CUP')), findsNothing);
    expect(enHoja(find.text('3.000 CUP')), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'A-06 · el historial cubre solo parte del periodo '
      'anterior: nota de cobertura, sin porcentaje',
      (tester) async {
    final hoyD = DateTime.now();
    String dia(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final hoy = dia(hoyD);
    // El dato más viejo cae DENTRO del periodo anterior
    // (ventana de 7 días → anterior = hace 14…7 días): la
    // cobertura del anterior es PARCIAL — ni entera fuera
    // ni completa.
    final hace10 = dia(hoyD.subtract(const Duration(days: 10)));
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _base(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.setMeta(
          'sync_estado_actividad',
          jsonEncode([
            _fila('${hoy}T09:00:00-05:00', 'pago_mensualidad',
                'Cliente Siete — 4000 CUP (mensual, efectivo)',
                cup: 4000),
            _fila('${hace10}T09:00:00-05:00', 'pago_mensualidad',
                'Cliente Siete — 4000 CUP (mensual, efectivo)',
                cup: 4000),
          ]));
    });
    await _montar(tester);
    await jornadaEsperar(tester, find.textContaining('Total cobrado'));
    // Ventana de 7 días desde la hoja de Periodo.
    await tester.tap(find.text('Últimas 500'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('7 días'));
    await tester.pumpAndSettle();
    await _abrirResumen(tester);
    expect(find.textContaining('no hay datos completos'),
        findsOneWidget);
    expect(find.textContaining('% vs'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
