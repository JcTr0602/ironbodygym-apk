/// ANUNCIOS P-08 — título validado en el editor y
/// comparación espejo del saneamiento de la RPC viva en
/// anuncioReflejaGuardado (adjudicación AN-04 + AH-07).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

AnuncioAdmin _fila({
  String? titulo,
  String cuerpo = 'Texto',
}) =>
    AnuncioAdmin(
      id: 5,
      titulo: titulo,
      cuerpoMd: cuerpo,
      audiencia: 'todos',
      clienteIds: const [],
      descartable: true,
      desde: null,
      hasta: null,
      activo: true,
      creadoEn: '2026-11-01T00:00:00Z',
      actualizadoEn: '2026-11-01T00:00:00Z',
    );

DatosAnuncio _enviado({String? titulo, String cuerpo = 'Texto'}) =>
    DatosAnuncio(
      id: 5,
      titulo: titulo,
      cuerpoMd: cuerpo,
      audiencia: 'todos',
      clienteIds: const [],
      descartable: true,
      desdeHabana: null,
      hastaHabana: null,
      activo: true,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  test('P-08 · título de 130 que el servidor guardó truncado SÍ refleja',
      () {
    final largo = 'A' * 130;
    expect(
      anuncioReflejaGuardado(
        actual: _fila(titulo: 'A' * 120),
        enviado: _enviado(titulo: largo),
        desdeIsoEnviado: null,
        hastaIsoEnviado: null,
      ),
      isTrue,
    );
  });

  test('P-08 · cuerpo con caracteres de control SÍ refleja tras sanear',
      () {
    expect(
      anuncioReflejaGuardado(
        actual: _fila(cuerpo: 'Hola mundo'),
        enviado: _enviado(cuerpo: 'Hola\x07 mundo\x00'),
        desdeIsoEnviado: null,
        hastaIsoEnviado: null,
      ),
      isTrue,
    );
    // Los saltos y tabuladores del cuerpo se conservan:
    // un cuerpo distinto en eso NO refleja.
    expect(
      anuncioReflejaGuardado(
        actual: _fila(cuerpo: 'Hola\nmundo'),
        enviado: _enviado(cuerpo: 'Hola mundo'),
        desdeIsoEnviado: null,
        hastaIsoEnviado: null,
      ),
      isFalse,
    );
  });

  test('P-08 · el saneamiento corta el título a 120 y quita controles',
      () {
    expect(tituloSaneadoRpc('  ${'B' * 130}  ').length, 120);
    expect(tituloSaneadoRpc('Ho\x01la'), 'Hola');
    expect(cuerpoSaneadoRpc('a\tb\nc\x02d'), 'a\tb\ncd');
  });

  testWidgets('P-08 · el editor bloquea un título de 121 con su mensaje',
      (tester) async {
    var guardarLlamado = false;
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async =>
            {'ok': true, 'anuncios': [filaAnuncio()]},
        guardarAnuncio: (d) async {
          guardarLlamado = true;
          return const {'ok': true};
        },
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [],
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Editar').evaluate().isNotEmpty);
    await tester.tap(find.text('Editar'));
    await asentarHastaAnuncios(tester,
        () => find.text('Guardar anuncio').evaluate().isNotEmpty);
    await tester.enterText(
        find.byType(TextField).first, 'X' * 121);
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(
        tester,
        () => find
            .text('El título no puede pasar de 120 caracteres')
            .evaluate()
            .isNotEmpty);
    expect(guardarLlamado, isFalse);
  });
}
