/// ANUNCIOS J-03 — «Anunciar llegada»: desde el Panel,
/// elegir productos abre el editor PRELLENADO como
/// BORRADOR (no publicado, ventana de 7 días, CTA a la
/// Vitrina). Nada se publica hasta guardar en el editor.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  testWidgets('J-03 · el borrador nace prellenado y sin publicar',
      (tester) async {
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
        cargarSuplementosAnuncio: () async => const [
          (nombre: 'Creatina ON 300g', precioTexto: '30 USD'),
          (nombre: 'Whey Gold 2lb', precioTexto: '45 USD'),
        ],
      ),
    ));
    await asentarHastaAnuncios(tester,
        () => find.text('Anunciar llegada').evaluate().isNotEmpty);
    await tester.tap(find.text('Anunciar llegada'));
    await asentarHastaAnuncios(tester,
        () => find.text('Creatina ON 300g').evaluate().isNotEmpty);
    await tester.tap(find.text('Creatina ON 300g'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Preparar anuncio'));
    await asentarHastaAnuncios(tester,
        () => find.text('Guardar anuncio').evaluate().isNotEmpty);
    // El editor se abre con el título del borrador.
    final campoTitulo =
        tester.widget<TextField>(find.byType(TextField).first);
    expect(campoTitulo.controller!.text, '¡Llegó mercancía nueva!');
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => capturado != null);
    expect(capturado!.id, isNull);
    expect(capturado!.activo, isFalse); // borrador
    expect(capturado!.cuerpoMd, contains('Creatina ON 300g'));
    expect(capturado!.cuerpoMd, contains('30 USD'));
    expect(capturado!.cuerpoMd, isNot(contains('Whey Gold')));
    expect(capturado!.ctaTipo, 'pantalla');
    expect(capturado!.ctaDestino, 'vitrina');
    expect(capturado!.hastaHabana, isNotNull);
    final dias = capturado!.hastaHabana!
        .difference(DateTime.now())
        .inDays;
    expect(dias, inInclusiveRange(6, 7));
  });
}
