/// ANUNCIOS J-02 — botón CTA opcional: validación pura
/// (https para web, número para WhatsApp, ruta conocida
/// para interno) y captura de los campos al guardar
/// desde el editor.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  test('J-02 · errorCtaAnuncio valida cada tipo', () {
    expect(errorCtaAnuncio(tipo: null, texto: null, destino: null),
        isNull);
    expect(
        errorCtaAnuncio(
            tipo: 'web', texto: 'Ver', destino: 'http://ejemplo.cu'),
        isNotNull);
    expect(
        errorCtaAnuncio(
            tipo: 'web', texto: 'Ver', destino: 'https://ejemplo.cu'),
        isNull);
    expect(
        errorCtaAnuncio(
            tipo: 'whatsapp', texto: 'Escribir', destino: '123'),
        isNotNull);
    expect(
        errorCtaAnuncio(
            tipo: 'whatsapp',
            texto: 'Escribir',
            destino: '+53 58191577'),
        isNull);
    expect(
        errorCtaAnuncio(
            tipo: 'pantalla', texto: 'Ir', destino: 'vitrina'),
        isNull);
    expect(
        errorCtaAnuncio(
            tipo: 'pantalla', texto: 'Ir', destino: 'no-existe'),
        isNotNull);
    expect(
        errorCtaAnuncio(
            tipo: 'web', texto: '  ', destino: 'https://ejemplo.cu'),
        isNotNull);
  });

  testWidgets('J-02 · el editor captura el CTA y bloquea un web '
      'sin https', (tester) async {
    DatosAnuncio? capturado;
    var intentos = 0;
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async =>
            {'ok': true, 'anuncios': [filaAnuncio()]},
        guardarAnuncio: (d) async {
          intentos++;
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
        () => find.text('Lleva un botón').evaluate().isNotEmpty);
    await tester.ensureVisible(find.text('Lleva un botón'));
    await tester.tap(find.text('Lleva un botón'));
    await asentarHastaAnuncios(
        tester,
        () => find
            .text('Texto del botón (p. ej. Ver en la Vitrina)')
            .evaluate()
            .isNotEmpty);
    await tester.enterText(
        find.widgetWithText(
            TextField, 'Texto del botón (p. ej. Ver en la Vitrina)'),
        'Ver en la Vitrina');
    // Tipo web con destino http: bloquea.
    await tester.tap(find.widgetWithText(ChoiceChip, 'Web'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(
        find.widgetWithText(TextField, 'Enlace (https://…)'),
        'http://ejemplo.cu');
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(
        tester,
        () => find
            .textContaining('debe ser un enlace https')
            .evaluate()
            .isNotEmpty);
    expect(intentos, 0);
    // Corregido a https: guarda con el CTA completo.
    await tester.enterText(
        find.widgetWithText(TextField, 'Enlace (https://…)'),
        'https://ejemplo.cu');
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => capturado != null);
    expect(capturado!.ctaTipo, 'web');
    expect(capturado!.ctaTexto, 'Ver en la Vitrina');
    expect(capturado!.ctaDestino, 'https://ejemplo.cu');
  });
}
