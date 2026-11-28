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

  test('P-04 · parseAlcanceAnuncio con la forma del contrato SQL final', () {
    // admin_anuncio_alcance → {ok, clientes:{total,
    // verian, fuera_sin_version,
    // fuera_version_no_juzgable, fuera_por_version},
    // invitados:{…}, total_verian}.
    final a = parseAlcanceAnuncio(const {
      'ok': true,
      'clientes': {
        'total': 60,
        'verian': 40,
        'fuera_sin_version': 5,
        'fuera_version_no_juzgable': 1,
        'fuera_por_version': 14,
      },
      'invitados': {
        'total': 20,
        'verian': 12,
        'fuera_sin_version': 2,
        'fuera_version_no_juzgable': 0,
        'fuera_por_version': 6,
      },
      'total_verian': 52,
    });
    expect(a!.clientes, 40); // verían, no el total
    expect(a.invitados, 12);
    expect(a.sinVersion, 7); // 5 + 2 fuera por sin versión
    expect(parseAlcanceAnuncio(const {'ok': true}), isNull);
    expect(parseAlcanceAnuncio(null), isNull);
    expect(parseAlcanceAnuncio('basura'), isNull);
    // La forma supuesta por el carril (conteos planos)
    // ya NO se acepta: no es el contrato.
    expect(
        parseAlcanceAnuncio(const {
          'clientes': 40,
          'invitados': 12,
          'sin_version_registrada': 7,
        }),
        isNull);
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
