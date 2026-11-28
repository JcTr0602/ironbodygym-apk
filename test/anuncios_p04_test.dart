/// ANUNCIOS P-04 — alcance estimado antes de guardar,
/// tras adaptador fino («espera contrato SQL»): con
/// estimador que responde, el editor lo muestra; con
/// estimador que devuelve null (RPC inexistente), el
/// editor no muestra nada y no se rompe.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  test('P-04 · parseAlcanceAnuncio tolerante', () {
    final a = parseAlcanceAnuncio(const {
      'clientes': 40,
      'invitados': 12,
      'sin_version_registrada': 7,
    });
    expect(a!.clientes, 40);
    expect(a.invitados, 12);
    expect(a.sinVersion, 7);
    expect(parseAlcanceAnuncio(const {'ok': true}), isNull);
    expect(parseAlcanceAnuncio(null), isNull);
    expect(parseAlcanceAnuncio('basura'), isNull);
  });

  testWidgets('P-04 · el editor muestra el alcance estimado',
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
        estimarAlcance: (_) async => const AlcanceAnuncio(
            clientes: 40, invitados: 12, sinVersion: 7),
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Editar').evaluate().isNotEmpty);
    await tester.tap(find.text('Editar'));
    await asentarHastaAnuncios(
        tester,
        () => find
            .textContaining('Alcance estimado: lo verían 40 clientes')
            .evaluate()
            .isNotEmpty);
    expect(find.textContaining('12 invitados'), findsWidgets);
  });

  testWidgets('P-04 · sin RPC de conteo, el editor no muestra '
      'alcance y sigue guardando', (tester) async {
    var guardado = false;
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async =>
            {'ok': true, 'anuncios': [filaAnuncio()]},
        guardarAnuncio: (_) async {
          guardado = true;
          return const {'ok': true};
        },
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [],
        estimarAlcance: (_) async => null,
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Editar').evaluate().isNotEmpty);
    await tester.tap(find.text('Editar'));
    await asentarHastaAnuncios(tester,
        () => find.text('Guardar anuncio').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Alcance estimado'), findsNothing);
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => guardado);
    expect(guardado, isTrue);
  });
}
