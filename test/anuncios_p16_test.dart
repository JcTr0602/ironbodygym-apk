/// ANUNCIOS P-16 — panel y selector que escalan:
/// ListView.builder, filtro Activos/Histórico, búsqueda
/// insensible a tildes y chips eliminables para los
/// destinatarios fantasma (adjudicación AN-10/AN-11).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  test('P-16 · plegarTextoBusqueda quita tildes y mayúsculas', () {
    expect(plegarTextoBusqueda('José Ñúñez'), 'jose nunez');
    expect(plegarTextoBusqueda('MARÍA'), 'maria');
  });

  testWidgets('P-16 · el listado es builder y el filtro separa '
      'activos de histórico', (tester) async {
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async => {
          'ok': true,
          'anuncios': [
            filaAnuncio(id: 1, titulo: 'Vigente'),
            filaAnuncio(id: 2, titulo: 'Retirado', activo: false),
          ],
        },
        guardarAnuncio: (_) async => const {'ok': true},
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [],
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Vigente').evaluate().isNotEmpty);
    final lista = tester.widget<ListView>(find.byType(ListView).first);
    expect(lista.childrenDelegate, isA<SliverChildBuilderDelegate>());
    // Por defecto (Activos) el retirado no se pinta.
    expect(find.text('Retirado'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Histórico'));
    await asentarHastaAnuncios(
        tester, () => find.text('Retirado').evaluate().isNotEmpty);
    expect(find.text('Vigente'), findsNothing);
  });

  testWidgets('P-16 · destinatario fantasma como chip eliminable y '
      'búsqueda sin tildes', (tester) async {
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
    await asentarHastaAnuncios(tester,
        () => find.text('Cliente #999').evaluate().isNotEmpty);
    expect(find.text('2 clientes elegidos'), findsOneWidget);
    // Quitar el fantasma: el contador baja a 1.
    await tester.tap(find
        .descendant(
            of: find.widgetWithText(Chip, 'Cliente #999'),
            matching: find.byIcon(Icons.cancel))
        .first);
    await asentarHastaAnuncios(tester,
        () => find.text('1 cliente elegido').evaluate().isNotEmpty);
    // Búsqueda sin tildes encuentra a José.
    await tester.enterText(
        find.widgetWithText(TextField, 'Buscar cliente'), 'jose');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('José Pérez'), findsOneWidget);
    expect(find.text('Ana Díaz'), findsNothing);
  });
}
