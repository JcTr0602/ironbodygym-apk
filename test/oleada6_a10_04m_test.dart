/// OLEADA 6 · A10-04·m — CIERRE MUERTA con evidencia: la
/// ficha (árbol 1.48) decía que `_buscarReal` cargaba
/// `allMirror('clientes')` en cada búsqueda/build del
/// panel de Premios. En el árbol actual eso YA NO vive:
/// `_buscarReal` solo se invoca desde `_cargarClientes`
/// (initState, reintento y vuelta del detalle) y el
/// `build` filtra la lista cacheada `_todos` en memoria.
/// Este test FIJA el criterio: teclear en el buscador no
/// vuelve a pedir la lista.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/panel_premios_clientes.dart';

void main() {
  testWidgets('A10-04·m · buscar filtra en memoria sin recargar la lista',
      (tester) async {
    var llamadas = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PremiosClientesTab(
          esDueno: () => true,
          buscarClientes: () async {
            llamadas++;
            return [
              (id: 7, nombre: 'Ana Prueba', telefono: '55551234'),
              (id: 8, nombre: 'Beto López', telefono: '55559876'),
            ];
          },
          cargarDetalle: (_) async => const {},
          cargarCatalogo: () async => const [],
          concederVale: (_, __, ___, ____) async => {'ok': true},
          reiniciarCiclo: (_, __) async => {'ok': true},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(llamadas, 1);
    expect(find.text('Ana Prueba'), findsOneWidget);
    expect(find.text('Beto López'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextField, 'Buscar cliente por nombre o teléfono'),
        'beto');
    await tester.pumpAndSettle();
    expect(find.text('Beto López'), findsOneWidget);
    expect(find.text('Ana Prueba'), findsNothing);
    await tester.enterText(
        find.widgetWithText(TextField, 'Buscar cliente por nombre o teléfono'),
        '555512');
    await tester.pumpAndSettle();
    expect(find.text('Ana Prueba'), findsOneWidget);
    expect(llamadas, 1,
        reason: 'la búsqueda NO recarga: filtra la lista cacheada');
  });
}
