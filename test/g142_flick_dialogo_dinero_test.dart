/// 1.42 (G142): el suelo del flick en el diálogo de
/// dinero REAL — reproduce la medición de la
/// adjudicación ADJ_N141-06 §N141-06-04.
///
/// La adjudicación midió en `DialogoAnularRecogida` a
/// 360×800: carril de 232 dp, recorrido útil 176 px, y
/// un flick de 55 dp a 700 px/s CONFIRMÓ la anulación
/// (55/176 = 0,31 del carril, por encima del suelo del
/// 25 % de la 1.41). Con el suelo del 40 % (G142) ese
/// mismo gesto ya NO confirma: el 40 % del recorrido
/// son ~70 px. Estos tests fijan ese comportamiento en
/// el diálogo real, no solo en la primitiva suelta.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/recogida.dart';

Finder get _pulgar => find.byKey(const ValueKey('deslizar-pulgar'));
Finder get _carril => find.byKey(const ValueKey('deslizar-carril'));

/// Abre el diálogo real y devuelve el resultado con el
/// que se cerró (null mientras sigue abierto).
Future<bool? Function()> _abrirDialogo(WidgetTester t) async {
  bool? resultado;
  await t.pumpWidget(MaterialApp(
    theme: AppTema.tacticoOscuro(),
    home: Scaffold(
      body: Builder(
        builder: (ctx) => ElevatedButton(
          onPressed: () async {
            resultado = await showDialog<bool>(
              context: ctx,
              builder: (_) => const DialogoAnularRecogida(
                nombre: 'Gabriel',
                monto: 5000,
                fecha: '2026-12-01',
              ),
            );
          },
          child: const Text('Abrir'),
        ),
      ),
    ),
  ));
  await t.tap(find.text('Abrir'));
  await t.pumpAndSettle();
  expect(find.text('Anular recogida'), findsOneWidget);
  return () => resultado;
}

void main() {
  group('G142 · suelo del flick en DialogoAnularRecogida', () {
    testWidgets('el flick de la adjudicación (55 dp a '
        '700 px/s) ya NO anula la recogida', (t) async {
      t.view.physicalSize = const Size(360, 800);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final resultado = await _abrirDialogo(t);
      // El carril del diálogo es el de la medición:
      // 232 dp de ancho, recorrido útil 176 px.
      final anchoCarril = t.getSize(_carril).width;
      expect(anchoCarril, greaterThan(200));
      expect(anchoCarril, lessThan(280));
      final recorrido = anchoCarril - 56;
      // 55 dp son 55/recorrido del carril: con el suelo
      // del 25 % confirmaban (0,31); con el del 40 %
      // (suelo en ~70 px) ya no.
      expect(55 / recorrido, lessThan(0.40));
      await t.fling(_pulgar, const Offset(55, 0), 700);
      await t.pumpAndSettle();
      expect(resultado(), isNull,
          reason: 'el diálogo sigue abierto: el flick '
              'corto no anuló nada');
      expect(find.text('Anular recogida'), findsOneWidget);
    });

    testWidgets('un flick que supera el suelo SÍ anula '
        'la recogida', (t) async {
      t.view.physicalSize = const Size(360, 800);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final resultado = await _abrirDialogo(t);
      final recorrido = t.getSize(_carril).width - 56;
      // 100 dp superan el suelo (~70 px) con holgura.
      expect(100 / recorrido, greaterThan(0.40));
      await t.fling(_pulgar, const Offset(100, 0), 700);
      await t.pumpAndSettle();
      expect(resultado(), isTrue);
      expect(find.text('Anular recogida'), findsNothing);
    });

    testWidgets('el borde del suelo en el diálogo: 2 dp '
        'por debajo no anula, 2 dp por encima sí', (t) async {
      t.view.physicalSize = const Size(360, 800);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      // Por debajo del suelo.
      var resultado = await _abrirDialogo(t);
      final recorrido = t.getSize(_carril).width - 56;
      final sueloPx = recorrido * 0.40;
      await t.fling(_pulgar, Offset(sueloPx - 2, 0), 700);
      await t.pumpAndSettle();
      expect(resultado(), isNull);
      expect(find.text('Anular recogida'), findsOneWidget);
      // Se cierra a mano y se reabre para el otro lado
      // del borde.
      await t.tap(find.text('Cancelar'));
      await t.pumpAndSettle();
      resultado = await _abrirDialogo(t);
      await t.fling(_pulgar, Offset(sueloPx + 2, 0), 700);
      await t.pumpAndSettle();
      expect(resultado(), isTrue);
      expect(find.text('Anular recogida'), findsNothing);
    });
  });
}
