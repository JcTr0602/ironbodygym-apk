/// ANUNCIOS J-08 — Duplicar (editor prellenado que
/// guarda como copia nueva, sin id) y plantillas
/// locales editables al crear.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  test('J-08 · hay 4 plantillas con título y cuerpo', () {
    expect(plantillasAnuncio.length, 4);
    expect(
        plantillasAnuncio.map((p) => p.nombre),
        containsAll([
          'Mantenimiento',
          'Llegada de suplementos',
          'Cambio de horario',
          'Aviso de mensualidad',
        ]));
    for (final p in plantillasAnuncio) {
      expect(p.titulo.isNotEmpty, isTrue);
      expect(p.cuerpo.isNotEmpty, isTrue);
    }
  });

  testWidgets('J-08 · Duplicar abre el editor prellenado y guarda '
      'sin id', (tester) async {
    DatosAnuncio? capturado;
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async => {
          'ok': true,
          'anuncios': [
            filaAnuncio(id: 7, titulo: 'Original', cuerpo: 'Cuerpo original'),
          ],
        },
        guardarAnuncio: (d) async {
          capturado = d;
          return const {'ok': true};
        },
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [],
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Duplicar').evaluate().isNotEmpty);
    await tester.tap(find.text('Duplicar'));
    await asentarHastaAnuncios(tester,
        () => find.text('Nuevo anuncio (copia)').evaluate().isNotEmpty);
    // Prellenado con el original.
    final campoTitulo = tester.widget<TextField>(
        find.byType(TextField).first);
    expect(campoTitulo.controller!.text, 'Original');
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => capturado != null);
    expect(capturado!.id, isNull);
    expect(capturado!.titulo, 'Original');
    expect(capturado!.cuerpoMd, 'Cuerpo original');
  });

  testWidgets('J-08 · una plantilla rellena título y cuerpo '
      'editables', (tester) async {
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
    // «Nuevo anuncio» es el FAB extendido.
    await tester.tap(find.text('Nuevo anuncio'));
    await asentarHastaAnuncios(tester,
        () => find.text('Cambio de horario').evaluate().isNotEmpty);
    await tester.tap(find.widgetWithText(ActionChip, 'Cambio de horario'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => capturado != null);
    expect(capturado!.titulo, 'Cambio de horario');
    expect(capturado!.cuerpoMd, contains('horario nuevo'));
  });
}
