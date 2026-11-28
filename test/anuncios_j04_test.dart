/// ANUNCIOS J-04 — interruptor «Volver a mostrar a
/// quienes ya lo cerraron»: apagado por defecto al
/// editar, y su valor viaja en DatosAnuncio.republicar
/// (parámetro nuevo, «espera contrato SQL»).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  testWidgets('J-04 · apagado por defecto; al encenderlo viaja '
      'republicar=true', (tester) async {
    final capturados = <DatosAnuncio>[];
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async =>
            {'ok': true, 'anuncios': [filaAnuncio()]},
        guardarAnuncio: (d) async {
          capturados.add(d);
          return const {'ok': true};
        },
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [],
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Editar').evaluate().isNotEmpty);
    await tester.tap(find.text('Editar'));
    await asentarHastaAnuncios(
        tester,
        () => find
            .text('Volver a mostrar a quienes ya lo cerraron')
            .evaluate()
            .isNotEmpty);
    final interruptor = tester.widget<SwitchListTile>(find.widgetWithText(
        SwitchListTile, 'Volver a mostrar a quienes ya lo cerraron'));
    expect(interruptor.value, isFalse);
    // Guardar sin tocarlo: republicar=false.
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => capturados.isNotEmpty);
    expect(capturados.single.republicar, isFalse);
    expect(capturados.single.usaCamposNuevos, isFalse);
  });

  testWidgets('J-04 · encendido viaja republicar=true', (tester) async {
    DatosAnuncio? capturado;
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async =>
            {'ok': true, 'anuncios': [filaAnuncio()]},
        guardarAnuncio: (d) async {
          capturado = d;
          return const {'ok': true};
        },
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [],
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Editar').evaluate().isNotEmpty);
    await tester.tap(find.text('Editar'));
    await asentarHastaAnuncios(
        tester,
        () => find
            .text('Volver a mostrar a quienes ya lo cerraron')
            .evaluate()
            .isNotEmpty);
    await tester.ensureVisible(
        find.text('Volver a mostrar a quienes ya lo cerraron'));
    await tester.tap(
        find.text('Volver a mostrar a quienes ya lo cerraron'));
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => capturado != null);
    expect(capturado!.republicar, isTrue);
    expect(capturado!.usaCamposNuevos, isTrue);
  });
}
