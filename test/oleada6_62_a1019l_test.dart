/// Oleada 6-2 · A10-19·l — CIERRE MUERTA con evidencia: la
/// ficha (árbol 1.48) señalaba el ciclo de vida del editor
/// de anuncios (initState/build/_DialogoEditorAnuncio).
/// En el árbol actual el editor YA crea sus controladores
/// en initState (panel_anuncios.dart:1455-1473) y los
/// libera TODOS en dispose (:1498-1507), y la pantalla
/// arranca su carga solo desde initState. Este test lo
/// fija: abrir el editor, escribir, cerrarlo y reabrirlo
/// no lanza (un controller usado tras dispose lanzaría) y
/// el editor reabierto nace limpio.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  testWidgets('A10-19·l · el editor abre, cierra y reabre limpio',
      (tester) async {
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async =>
            {'ok': true, 'anuncios': [filaAnuncio()]},
        guardarAnuncio: (_) async => const {'ok': true},
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [],
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Nuevo anuncio').evaluate().isNotEmpty);

    // Primera apertura: se escribe y se cierra sin guardar.
    await tester.tap(find.text('Nuevo anuncio'));
    await asentarHastaAnuncios(
        tester, () => find.text('Guardar anuncio').evaluate().isNotEmpty);
    final campoTitulo = find.byType(TextField).first;
    await tester.enterText(campoTitulo, 'Titulo efimero');
    expect(find.text('Titulo efimero'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await asentarHastaAnuncios(
        tester, () => find.text('Guardar anuncio').evaluate().isEmpty);
    expect(tester.takeException(), isNull);

    // Segunda apertura: nace limpio (controladores nuevos
    // de initState, no los dispuestos de la primera).
    await tester.tap(find.text('Nuevo anuncio'));
    await asentarHastaAnuncios(
        tester, () => find.text('Guardar anuncio').evaluate().isNotEmpty);
    expect(find.text('Titulo efimero'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancelar'));
    await asentarHastaAnuncios(
        tester, () => find.text('Guardar anuncio').evaluate().isEmpty);
    expect(tester.takeException(), isNull);
  });
}
