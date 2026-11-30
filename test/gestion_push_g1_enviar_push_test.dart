/// G1 (push) — interruptor «Enviar aviso al teléfono» en
/// el editor de anuncios de Gestión: apagado por defecto
/// (también al editar: no es un campo del anuncio, es la
/// orden de este guardado), desacoplado de categoría y
/// fijado, y viaja en DatosAnuncio como enviarPush —
/// que además fuerza el contrato extendido
/// (usaCamposNuevos) para que _guardarReal adjunte
/// p_enviar_push a la RPC.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

DatosAnuncio _datos({bool enviarPush = false}) => DatosAnuncio(
      id: null,
      titulo: 'Aviso',
      cuerpoMd: 'Texto del aviso.',
      audiencia: 'todos',
      clienteIds: const [],
      descartable: true,
      desdeHabana: null,
      hastaHabana: null,
      activo: true,
      enviarPush: enviarPush,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  test('G1 · enviarPush forma parte del contrato extendido', () {
    expect(_datos().enviarPush, isFalse);
    expect(_datos().usaCamposNuevos, isFalse);
    expect(_datos(enviarPush: true).usaCamposNuevos, isTrue);
  });

  testWidgets(
      'G1 · al editar sin «volver a mostrar» el interruptor '
      'está DESHABILITADO (G-INT-12); con republicar se '
      'habilita y el valor viaja en el guardado',
      (tester) async {
    DatosAnuncio? capturado;
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async => {
          'ok': true,
          'anuncios': [filaAnuncio(id: 3, titulo: 'El aviso')],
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
        tester, () => find.text('Editar').evaluate().isNotEmpty);
    final botonEditar = tester.widget<FilledButton>(find.ancestor(
        of: find.text('Editar'),
        matching: find.byType(FilledButton)));
    botonEditar.onPressed!();
    await tester.pump(const Duration(milliseconds: 300));
    await asentarHastaAnuncios(
        tester,
        () => find
            .text('Enviar aviso al teléfono')
            .evaluate()
            .isNotEmpty);
    SwitchListTile interruptorPush() => tester.widget<SwitchListTile>(
        find.widgetWithText(
            SwitchListTile, 'Enviar aviso al teléfono'));
    // Editando sin republicar: deshabilitado y apagado —
    // un guardado que no publica no puede empujar, y la
    // UI ya no deja creer lo contrario.
    expect(interruptorPush().value, isFalse);
    expect(interruptorPush().onChanged, isNull);
    // Al activar «Volver a mostrar», el interruptor se
    // habilita y su valor viaja en el guardado.
    final interruptorRepublicar = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile,
            'Volver a mostrar a quienes ya lo cerraron'));
    interruptorRepublicar.onChanged!(true);
    await tester.pump(const Duration(milliseconds: 200));
    expect(interruptorPush().onChanged, isNotNull);
    interruptorPush().onChanged!(true);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => capturado != null);
    expect(capturado!.republicar, isTrue);
    expect(capturado!.enviarPush, isTrue);
    expect(capturado!.usaCamposNuevos, isTrue);
  });

  testWidgets(
      'G-INT-12 · encender el empuje y luego apagar '
      '«volver a mostrar»: el guardado sale SIN empuje '
      'aunque el interruptor se hubiera encendido',
      (tester) async {
    DatosAnuncio? capturado;
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async => {
          'ok': true,
          'anuncios': [filaAnuncio(id: 5, titulo: 'El aviso')],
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
        tester, () => find.text('Editar').evaluate().isNotEmpty);
    final botonEditar = tester.widget<FilledButton>(find.ancestor(
        of: find.text('Editar'),
        matching: find.byType(FilledButton)));
    botonEditar.onPressed!();
    await tester.pump(const Duration(milliseconds: 300));
    await asentarHastaAnuncios(
        tester,
        () => find
            .text('Enviar aviso al teléfono')
            .evaluate()
            .isNotEmpty);
    SwitchListTile interruptorPush() => tester.widget<SwitchListTile>(
        find.widgetWithText(
            SwitchListTile, 'Enviar aviso al teléfono'));
    SwitchListTile interruptorRepublicar() =>
        tester.widget<SwitchListTile>(find.widgetWithText(
            SwitchListTile,
            'Volver a mostrar a quienes ya lo cerraron'));
    interruptorRepublicar().onChanged!(true);
    await tester.pump(const Duration(milliseconds: 200));
    interruptorPush().onChanged!(true);
    await tester.pump(const Duration(milliseconds: 200));
    expect(interruptorPush().value, isTrue);
    // Se apaga «volver a mostrar»: el empuje queda
    // deshabilitado y forzado a apagado en el acto.
    interruptorRepublicar().onChanged!(false);
    await tester.pump(const Duration(milliseconds: 200));
    expect(interruptorPush().value, isFalse);
    expect(interruptorPush().onChanged, isNull);
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => capturado != null);
    expect(capturado!.enviarPush, isFalse,
        reason: 'el dato viaja forzado a false: la UI no '
            'es la única barrera');
  });

  testWidgets('G1 · guardar sin tocarlo no empuja', (tester) async {
    DatosAnuncio? capturado;
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async => {
          'ok': true,
          'anuncios': [filaAnuncio(id: 4, titulo: 'Otro aviso')],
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
        tester, () => find.text('Editar').evaluate().isNotEmpty);
    final botonEditar = tester.widget<FilledButton>(find.ancestor(
        of: find.text('Editar'),
        matching: find.byType(FilledButton)));
    botonEditar.onPressed!();
    await tester.pump(const Duration(milliseconds: 300));
    await asentarHastaAnuncios(
        tester,
        () => find
            .text('Enviar aviso al teléfono')
            .evaluate()
            .isNotEmpty);
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => capturado != null);
    expect(capturado!.enviarPush, isFalse);
  });
}
