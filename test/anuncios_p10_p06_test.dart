/// ANUNCIOS P-10 + P-06 — vista previa fiel y imágenes
/// bajo control (adjudicación AH-01 / A3): la previa del
/// editor y la tarjeta del panel usan CuerpoAnuncioGestion
/// (hoja de la casa, título, barra de la banda, enlaces
/// tocables validados e imageBuilder con tope ≈220 dp y
/// sustituto discreto ante fallo).
library;

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/markdown_anuncios.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  test('P-10 · solo http/https son enlaces abribles', () {
    expect(esEnlaceAbribleAnuncio('https://wa.me/5350000000'), isTrue);
    expect(esEnlaceAbribleAnuncio('http://ejemplo.cu'), isTrue);
    expect(esEnlaceAbribleAnuncio('intent://x#Intent'), isFalse);
    expect(esEnlaceAbribleAnuncio('tel:+5350000000'), isFalse);
    expect(esEnlaceAbribleAnuncio(null), isFalse);
    expect(esEnlaceAbribleAnuncio(''), isFalse);
  });

  testWidgets('P-10/P-06 · la tarjeta usa la hoja, el imageBuilder '
      'y onTapLink; la imagen inválida no rompe ni estira',
      (tester) async {
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async => {
          'ok': true,
          'anuncios': [
            filaAnuncio(
              cuerpo: 'Mira ![foto](https://invalida.invalid/x.png) '
                  'y [entra](https://ejemplo.cu)',
            ),
          ],
        },
        guardarAnuncio: (_) async => const {'ok': true},
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [],
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.byType(MarkdownBody).evaluate().isNotEmpty);
    final md = tester.widget<MarkdownBody>(find.byType(MarkdownBody));
    expect(md.styleSheet, isNotNull);
    expect(md.imageBuilder, isNotNull);
    expect(md.onTapLink, isNotNull);
    // El imageBuilder produce un sustituto acotado ante
    // una URL que no carga (en test, la red falla).
    final w = imagenMarkdownAnuncio(
        Uri.parse('https://invalida.invalid/x.png'), null, 'foto');
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: w)));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Imagen no disponible sin conexión'), findsOneWidget);
    final caja = tester.widget<ConstrainedBox>(find.ancestor(
      of: find.text('Imagen no disponible sin conexión'),
      matching: find.byType(ConstrainedBox),
    ));
    expect(caja.constraints.maxHeight, 220);
  });

  testWidgets('P-10 · la previa del editor pinta título y hoja',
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
        tester, () => find.text('Editar').evaluate().isNotEmpty);
    await tester.tap(find.text('Editar'));
    await asentarHastaAnuncios(tester,
        () => find.text('Vista previa').evaluate().isNotEmpty);
    await tester.tap(find.text('Vista previa'));
    await tester.pump(const Duration(milliseconds: 300));
    // El título del anuncio aparece dentro de la previa
    // (además del campo de título del formulario).
    expect(find.text('Aviso de prueba'), findsWidgets);
    final mds = tester
        .widgetList<MarkdownBody>(find.byType(MarkdownBody))
        .toList();
    expect(mds, isNotEmpty);
    expect(mds.every((m) => m.styleSheet != null), isTrue);
    expect(mds.every((m) => m.onTapLink != null), isTrue);
  });
}
