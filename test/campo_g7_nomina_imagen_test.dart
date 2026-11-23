/// 1.37 (CAMPO-G7): guarda de layout de la foto del cierre
/// de nómina reordenada como póster. No es muestra visual
/// (eso se juzga sobre captura real en el banco): afirma
/// que la composición no desborda ni corta textos al ancho
/// de póster, que el desglose son filas alineadas (no la
/// línea corrida con «·»), que las filas en cero no nacen
/// y que el neto de la individual aparece UNA sola vez.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart' show fmtMonto;
import 'package:ironbody_gym/ui/cierre_nomina_imagen.dart';

/// Caso completo: TODOS los conceptos con importe.
const _completa = FilaCierreNomina(
  nombre: 'Duany',
  base: 11850,
  bono: 0,
  comision: 500,
  adelantos: 500,
  deuda: 250,
  neto: 11600,
  liquidada: false,
);

/// Caso mínimo: solo base (todo lo demás en cero).
const _minima = FilaCierreNomina(
  nombre: 'Gabriel',
  base: 6000,
  bono: 0,
  comision: 0,
  adelantos: 0,
  deuda: 0,
  neto: 6000,
  liquidada: true,
);

/// Bono negativo = descuento (H-B3).
const _conDescuento = FilaCierreNomina(
  nombre: 'Duany',
  base: 6000,
  bono: -500,
  comision: 0,
  adelantos: 0,
  deuda: 0,
  neto: 5500,
  liquidada: false,
);

Widget _imagen(List<FilaCierreNomina> filas,
    {bool individual = false}) {
  return MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: ImagenCierreNomina(
          mesEtiqueta: 'Noviembre de 2026',
          generadoEtiqueta:
              'Generada el 19 de noviembre de 2026 · Iron Body Gym',
          filas: filas,
          individual: individual,
        ),
      ),
    ),
  );
}

List<String> _textos(WidgetTester tester) => tester
    .widgetList<Text>(find.descendant(
        of: find.byType(ImagenCierreNomina),
        matching: find.byType(Text)))
    .map((t) => t.data ?? '')
    .toList();

void main() {
  testWidgets('individual completa: filas alineadas, sin '
      'línea corrida ni desborde al ancho de póster',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_imagen(const [_completa], individual: true));
    await tester.pump();
    expect(tester.takeException(), isNull);

    final textos = _textos(tester);
    // Cada concepto es su PROPIA fila (texto exacto), no
    // un tramo de una línea corrida.
    expect(find.text('Base'), findsOneWidget);
    expect(find.text('Comisión'), findsOneWidget);
    expect(find.text('Adelantos'), findsOneWidget);
    expect(find.text('Deuda'), findsOneWidget);
    expect(find.text('${fmtMonto(11850)} CUP'), findsOneWidget);
    expect(find.text('+${fmtMonto(500)} CUP'), findsOneWidget);
    expect(find.text('−${fmtMonto(250)} CUP'), findsOneWidget);
    // La línea corrida vieja unía TODOS los conceptos en
    // UN solo texto: ningún texto de la foto puede llevar
    // dos conceptos a la vez.
    const conceptos = [
      'Base',
      'Bono',
      'Descuento',
      'Comisión',
      'Adelantos',
      'Deuda',
    ];
    for (final t in textos) {
      final lleva =
          conceptos.where((c) => t.contains(c)).length;
      expect(lleva, lessThanOrEqualTo(1), reason: t);
    }
    expect(textos.where((t) => t.startsWith('Neto: ')),
        isEmpty);
    // La columna de importes está alineada: Base y
    // Comisión comparten el mismo borde derecho.
    final rBase = tester.getRect(find.text('${fmtMonto(11850)} CUP'));
    final rCom = tester.getRect(find.text('+${fmtMonto(500)} CUP'));
    expect(rBase.right, closeTo(rCom.right, 0.5));
    // El neto, UNA sola vez en toda la foto.
    expect(
        textos.where((t) => t.contains(fmtMonto(11600))).length, 1);
    expect(find.text('NETO A PAGAR'), findsOneWidget);
    // El logo va completo: contain, nunca cover recortando.
    final imagen = tester.widget<Image>(find.byType(Image));
    expect(imagen.fit, BoxFit.contain);
  });

  testWidgets('individual mínima: las filas en cero no '
      'nacen y el neto sigue una sola vez', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_imagen(const [_minima], individual: true));
    await tester.pump();
    expect(tester.takeException(), isNull);

    expect(find.text('Base'), findsOneWidget);
    for (final ausente in [
      'Bono',
      'Descuento',
      'Comisión',
      'Adelantos',
      'Deuda',
    ]) {
      expect(find.text(ausente), findsNothing, reason: ausente);
    }
    // El neto es UNA fila protagonista (no el corrido
    // «Neto: X» de antes ni un duplicado en el pie).
    expect(find.text('Neto: ${fmtMonto(6000)} CUP'),
        findsNothing);
    // 1.39 (G-A-24): la fila mínima está LIQUIDADA: junto
    // al sello «✓ Liquidada» el neto se rotula «NETO»,
    // nunca «NETO A PAGAR» (la expectativa anterior
    // afirmaba la contradicción que el hallazgo corrige).
    expect(find.text('NETO A PAGAR'), findsNothing);
    expect(find.text('NETO'), findsOneWidget);
    expect(find.text('✓ Liquidada'), findsOneWidget);
  });

  testWidgets('bono negativo se rotula Descuento en su '
      'propia fila', (tester) async {
    await tester.pumpWidget(
        _imagen(const [_conDescuento], individual: true));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Descuento'), findsOneWidget);
    expect(find.text('Bono'), findsNothing);
    expect(find.text('−${fmtMonto(500)} CUP'), findsOneWidget);
  });

  testWidgets('conjunta: neto por entrenador y TOTAL A '
      'PAGAR del conjunto, sin desborde', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        _imagen(const [_completa, _minima]));
    await tester.pump();
    expect(tester.takeException(), isNull);

    expect(find.text('Neto'), findsNWidgets(2));
    expect(find.text('TOTAL A PAGAR'), findsOneWidget);
    // El total excluye al liquidado (Gabriel): solo el
    // neto de Duany.
    expect(find.text('${fmtMonto(11600)} CUP'), findsNWidgets(2));
    expect(find.text('Sin liquidar'), findsOneWidget);
    expect(find.text('✓ Liquidada'), findsOneWidget);
    // Sin línea corrida: ningún texto une dos conceptos.
    const conceptos = [
      'Base',
      'Bono',
      'Descuento',
      'Comisión',
      'Adelantos',
      'Deuda',
    ];
    for (final t in _textos(tester)) {
      expect(conceptos.where((c) => t.contains(c)).length,
          lessThanOrEqualTo(1),
          reason: t);
    }
  });
}
