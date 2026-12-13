/// OLEADA 6 · A10-01·l — el editor de anuncios usa los
/// nombres plegados y el conjunto de ids PRECALCULADOS
/// al cargar los clientes (no replega toda la lista en
/// cada build): el filtro por búsqueda y los fantasmas
/// se comportan igual que antes del arreglo.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  testWidgets('A10-01·l · búsqueda con caché de plegados y fantasma',
      (tester) async {
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async => {
          'ok': true,
          'anuncios': [
            filaAnuncio(
              audiencia: 'especificos',
              clienteIds: const [1, 999],
            ),
          ],
        },
        guardarAnuncio: (_) async => const {'ok': true},
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [
          (id: 1, nombre: 'José Pérez'),
          (id: 2, nombre: 'Ana Díaz'),
        ],
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Editar').evaluate().isNotEmpty);
    await tester.tap(find.text('Editar'));
    // El fantasma (999) sale del conjunto precalculado.
    await asentarHastaAnuncios(tester,
        () => find.text('Cliente #999').evaluate().isNotEmpty);
    expect(find.text('2 clientes elegidos'), findsOneWidget);
    // Teclear en el título dispara rebuilds del diálogo:
    // el filtro sigue usando el plegado cacheado.
    await tester.enterText(
        find.widgetWithText(TextField, 'Buscar cliente'), 'jose');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('José Pérez'), findsOneWidget);
    expect(find.text('Ana Díaz'), findsNothing);
    await tester.enterText(
        find.widgetWithText(TextField, 'Buscar cliente'), 'DIAZ');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Ana Díaz'), findsOneWidget);
    expect(find.text('José Pérez'), findsNothing);
  });
}
