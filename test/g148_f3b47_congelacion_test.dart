import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/fila_congelacion.dart';

/// F3B-47 · Congelaciones y Congelados: una sola plantilla
/// de fila (64 dp, avatar de iniciales, nombre, subtítulo).
void main() {
  testWidgets('FilaCongelacion: 64 dp, iniciales, nombre y subtítulo',
      (t) async {
    var toques = 0;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: FilaCongelacion(
          nombre: 'Ana Pérez López',
          subtitulo: 'Congelación hasta 20/01/2027',
          onTap: () => toques++,
          trailing: const Text('Descongelar'),
        ),
      ),
    ));
    expect(find.text('Ana Pérez López'), findsOneWidget);
    expect(find.text('Congelación hasta 20/01/2027'), findsOneWidget);
    expect(find.text('AP'), findsOneWidget);
    final alto = t.getSize(find.byType(FilaCongelacion)).height;
    expect(alto, greaterThanOrEqualTo(64));
    await t.tap(find.byType(FilaCongelacion));
    expect(toques, 1);
  });

  testWidgets('nombre vacío no rompe las iniciales', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: FilaCongelacion(nombre: '', subtitulo: '—'),
      ),
    ));
    expect(find.text('?'), findsOneWidget);
  });
}
