/// ANUNCIOS P1 (Gestión) — el mensaje prellenado del CTA
/// de WhatsApp (cta_mensaje) se cablea punta a punta:
/// - el payload de guardado lo manda como p_cta_mensaje
///   SOLO dentro del bloque extendido (sin campos nuevos
///   el payload es el de siempre: un servidor sin el SQL
///   desplegado sigue reconociendo la llamada);
/// - usaCamposNuevos lo cuenta como campo nuevo (exige
///   el SQL de P1);
/// - el parseo de la lista lo lee y la copia local lo
///   conserva;
/// - la verificación del guardado lo compara contra la
///   fila recargada;
/// - el editor, al guardar una edición con CTA de
///   WhatsApp, envía el mensaje sembrado desde la fila.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

DatosAnuncio _datos({
  String? ctaTipo,
  String? ctaTexto,
  String? ctaDestino,
  String? ctaMensaje,
}) =>
    DatosAnuncio(
      id: null,
      titulo: 'Aviso',
      cuerpoMd: 'Texto del aviso.',
      audiencia: 'todos',
      clienteIds: const [],
      descartable: true,
      desdeHabana: null,
      hastaHabana: null,
      activo: true,
      ctaTipo: ctaTipo,
      ctaTexto: ctaTexto,
      ctaDestino: ctaDestino,
      ctaMensaje: ctaMensaje,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  test('P1 · sin campos nuevos el payload NO lleva p_cta_mensaje',
      () {
    final p = payloadGuardarAnuncio(_datos());
    expect(p.containsKey('p_cta_mensaje'), isFalse);
    expect(_datos().usaCamposNuevos, isFalse);
  });

  test('P1 · con CTA de WhatsApp el payload lleva p_cta_mensaje',
      () {
    final d = _datos(
      ctaTipo: 'whatsapp',
      ctaTexto: 'Escribir',
      ctaDestino: '58191577',
      ctaMensaje: 'Quiero la creatina del anuncio',
    );
    expect(d.usaCamposNuevos, isTrue);
    final p = payloadGuardarAnuncio(d);
    expect(p['p_cta_mensaje'], 'Quiero la creatina del anuncio');
    expect(p['p_cta_tipo'], 'whatsapp');
  });

  test('P1 · el mensaje solo ya fuerza el contrato extendido', () {
    final d = _datos(ctaMensaje: 'Solo el mensaje');
    expect(d.usaCamposNuevos, isTrue);
    expect(payloadGuardarAnuncio(d)['p_cta_mensaje'],
        'Solo el mensaje');
  });

  test('P1 · el parseo lee cta_mensaje y la copia lo conserva', () {
    final a = parseAnunciosAdmin({
      'ok': true,
      'anuncios': [
        filaAnuncio(extra: const {
          'fijado': false,
          'cta_tipo': 'whatsapp',
          'cta_texto': 'Escribir',
          'cta_destino': '58191577',
          'cta_mensaje': 'Mensaje guardado',
        }),
      ],
    }).single;
    expect(a.ctaMensaje, 'Mensaje guardado');
    expect(anuncioAdminAJson(a)['cta_mensaje'], 'Mensaje guardado');
  });

  test('P1 · la verificación del guardado compara el mensaje', () {
    AnuncioAdmin actual(String? mensaje) => parseAnunciosAdmin({
          'ok': true,
          'anuncios': [
            filaAnuncio(extra: {
              'fijado': false,
              'categoria': 'aviso',
              'cta_tipo': 'whatsapp',
              'cta_texto': 'Escribir',
              'cta_destino': '58191577',
              if (mensaje != null) 'cta_mensaje': mensaje,
            }),
          ],
        }).single;
    // El enviado se construye contra los textos base
    // de la fila del arnés.
    const enviadoFila = DatosAnuncio(
      id: 9,
      titulo: 'Aviso de prueba',
      cuerpoMd: 'Texto del aviso.',
      audiencia: 'todos',
      clienteIds: [],
      descartable: true,
      desdeHabana: null,
      hastaHabana: null,
      activo: true,
      categoria: 'aviso',
      ctaTipo: 'whatsapp',
      ctaTexto: 'Escribir',
      ctaDestino: '58191577',
      ctaMensaje: 'Hola',
    );
    expect(
        anuncioReflejaGuardado(
            actual: actual('Hola'),
            enviado: enviadoFila,
            desdeIsoEnviado: null,
            hastaIsoEnviado: null),
        isTrue);
    expect(
        anuncioReflejaGuardado(
            actual: actual('Otro mensaje'),
            enviado: enviadoFila,
            desdeIsoEnviado: null,
            hastaIsoEnviado: null),
        isFalse,
        reason: 'un mensaje distinto no refleja el guardado');
    expect(
        anuncioReflejaGuardado(
            actual: actual(null),
            enviado: enviadoFila,
            desdeIsoEnviado: null,
            hastaIsoEnviado: null),
        isFalse,
        reason: 'si la fila no trae el mensaje, no aterrizó');
  });

  testWidgets(
      'P1 · al editar, el guardado envía el mensaje sembrado '
      'desde la fila', (tester) async {
    DatosAnuncio? capturado;
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async => {
          'ok': true,
          'anuncios': [
            filaAnuncio(extra: const {
              'fijado': false,
              'categoria': 'aviso',
              'cta_tipo': 'whatsapp',
              'cta_texto': 'Escribir',
              'cta_destino': '58191577',
              'cta_mensaje': 'Mensaje semilla',
            }),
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
        tester, () => find.text('Editar').evaluate().isNotEmpty);
    await tester.tap(find.text('Editar'));
    await asentarHastaAnuncios(tester,
        () => find.text('Guardar anuncio').evaluate().isNotEmpty);
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => capturado != null);
    expect(capturado, isNotNull);
    expect(capturado!.ctaTipo, 'whatsapp');
    expect(capturado!.ctaMensaje, 'Mensaje semilla');
  });
}
