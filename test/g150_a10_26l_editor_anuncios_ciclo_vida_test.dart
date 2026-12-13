/// A10-26·l (Gestión 1.50) — criterio de ciclo de vida del
/// editor de anuncios: cerrar/desmontar el diálogo DURANTE
/// una operación async (guardar / estimar alcance) no debe
/// actuar tras el dispose (ni setState ni Navigator sobre un
/// contexto muerto). El código vivo ya trae la guarda
/// `mounted` tras cada await del State del editor
/// (_cargarClientes, _elegirImagen, _actualizarAlcance con
/// generación, _elegirFecha, _enviar): este test fija ese
/// criterio para que una regresión lo rompa en rojo.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  testWidgets('A10-26·l · guardar en vuelo y el árbol se desmonta: '
      'al completar no hay excepción ni acción tras dispose',
      (tester) async {
    final guardar = Completer<Map<String, dynamic>>();
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async =>
            {'ok': true, 'anuncios': [filaAnuncio()]},
        guardarAnuncio: (_) => guardar.future,
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [],
        estimarAlcance: (_) async => null,
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Editar').evaluate().isNotEmpty);
    await tester.tap(find.text('Editar'));
    await asentarHastaAnuncios(
        tester, () => find.text('Guardar anuncio').evaluate().isNotEmpty);
    await tester.tap(find.text('Guardar anuncio'));
    await tester.pump(const Duration(milliseconds: 100));
    // El guardado sigue en vuelo: se desmonta TODO el árbol
    // (la pantalla madre desaparece con el diálogo dentro).
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump();
    guardar.complete(const {'ok': true});
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('A10-26·l · alcance en vuelo y el editor se desmonta: '
      'la respuesta tardía no actúa tras dispose', (tester) async {
    final alcance = Completer<AlcanceAnuncio?>();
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
        estimarAlcance: (_) => alcance.future,
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Editar').evaluate().isNotEmpty);
    await tester.tap(find.text('Editar'));
    await asentarHastaAnuncios(
        tester, () => find.text('Guardar anuncio').evaluate().isNotEmpty);
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump();
    alcance.complete(const AlcanceAnuncio(
        clientes: 3, invitados: 1, sinVersion: 0));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
