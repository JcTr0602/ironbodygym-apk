// 1.50 B7-04: la recarga sobre datos se anuncia y la banda
// de error nombra la fuente.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/carga_honesta.dart';
import 'package:ironbody_gym/ui/carga_honesta_widgets.dart';

void main() {
  final hora = DateTime(2026, 12, 13, 9, 30);

  testWidgets('recarga con dato conservado: banda «Actualizando»',
      (tester) async {
    final estado = EstadoFuente<int>.datos(7, verificadoEn: hora).aCargando();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: VistaFuente<int>(
          estado: estado,
          nombreFuente: 'los cobros',
          conDatos: (v) => Text('dato $v'),
        ),
      ),
    ));
    expect(find.textContaining('Actualizando los cobros'), findsOneWidget);
    expect(find.textContaining('datos de las'), findsOneWidget);
    expect(find.text('dato 7'), findsOneWidget);
  });

  testWidgets('error sobre datos: la banda nombra la fuente', (tester) async {
    final estado = EstadoFuente<int>.datos(7, verificadoEn: hora)
        .aError(Exception('x'), hora);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: VistaFuente<int>(
          estado: estado,
          nombreFuente: 'los cobros',
          conDatos: (v) => Text('dato $v'),
        ),
      ),
    ));
    expect(find.textContaining('No se pudo actualizar los cobros'),
        findsOneWidget);
    expect(find.text('dato 7'), findsOneWidget);
  });

  testWidgets('dato fresco sin recarga: sin banda', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: VistaFuente<int>(
          estado: EstadoFuente<int>.datos(3, verificadoEn: hora),
          conDatos: (v) => Text('dato $v'),
        ),
      ),
    ));
    expect(find.textContaining('Actualizando'), findsNothing);
    expect(find.text('dato 3'), findsOneWidget);
  });
}
