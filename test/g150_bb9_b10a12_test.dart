/// 1.50 (B10a-12, CONFIRMADA) — el cuerpo tocable del
/// aviso (la puerta a su detalle, regla de Jc F3S-01)
/// garantiza 48 dp de alto y se anuncia como botón:
/// una línea medía ≈24 dp y era el blanco más bajo de
/// la barra.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';

void main() {
  testWidgets('B10a-12: el cuerpo del aviso mide ≥48 y abre su detalle',
      (tester) async {
    var detalle = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => mostrarSnack(
              ctx,
              'Aviso de una línea',
              detalle: 'El detalle completo del aviso',
              alAbrirDetalle: () => detalle++,
            ),
            child: const Text('avisar'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('avisar'));
    await tester.pumpAndSettle();
    final cuerpo = find.byKey(const ValueKey('aviso-cuerpo-tocable'));
    expect(cuerpo, findsOneWidget);
    expect(tester.getSize(cuerpo).height, greaterThanOrEqualTo(48));
    await tester.tap(cuerpo);
    await tester.pumpAndSettle();
    expect(detalle, 1);
  });
}
