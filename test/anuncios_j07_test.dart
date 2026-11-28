/// ANUNCIOS J-07 — imagen controlada del anuncio: la
/// compresión cumple el presupuesto (≤960 px, ≤150 KB)
/// y el editor muestra la foto con hueco fijo y opción
/// de quitarla (al guardar, viaja sin imagen).
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/imagen_anuncio.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  test('J-07 · comprimirImagenAnuncio cumple ancho y peso', () async {
    // Una foto sintética grande (2000×1200) con gradiente.
    final foto = img.Image(width: 2000, height: 1200);
    for (var y = 0; y < foto.height; y++) {
      for (var x = 0; x < foto.width; x++) {
        foto.setPixelRgb(
            x, y, x * 255 ~/ foto.width, y * 255 ~/ foto.height, 128);
      }
    }
    final png = img.encodePng(foto);
    final res = await comprimirImagenAnuncio(Uint8List.fromList(png));
    expect(res, isNotNull);
    expect(res!.bytes.length, lessThanOrEqualTo(bytesMaxImagenAnuncio));
    final decodificada = img.decodeImage(res.bytes);
    expect(decodificada, isNotNull);
    expect(decodificada!.width,
        lessThanOrEqualTo(anchoMaxImagenAnuncio));
  });

  testWidgets('J-07 · el editor muestra la foto y «Quitar imagen» '
      'la retira del guardado', (tester) async {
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
              'imagen_url': 'https://ejemplo.cu/anuncios/foto.webp',
            }),
          ],
        },
        guardarAnuncio: (d) async {
          capturado = d;
          return const {'ok': true};
        },
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [],
        subirImagenAnuncio: (bytes, ext) async =>
            'https://ejemplo.cu/anuncios/nueva.webp',
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Editar').evaluate().isNotEmpty);
    // La tarjeta con foto es alta y su «Editar» queda
    // bajo el FAB en el viewport de test: se invoca la
    // acción del botón directamente.
    final botonEditar = tester.widget<FilledButton>(find.ancestor(
      of: find.text('Editar'),
      matching: find.byType(FilledButton),
    ));
    botonEditar.onPressed!();
    await asentarHastaAnuncios(tester,
        () => find.text('Quitar imagen').evaluate().isNotEmpty);
    // La sección de foto queda abajo en el diálogo y el
    // scroll del AlertDialog no se deja arrastrar en el
    // entorno de test: se invoca la acción del botón
    // directamente (lo que se prueba es el estado).
    final botonQuitar = tester.widget<TextButton>(find.ancestor(
      of: find.text('Quitar imagen'),
      matching: find.byType(TextButton),
    ));
    botonQuitar.onPressed!();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Añadir imagen'), findsOneWidget);
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => capturado != null);
    expect(capturado!.imagenUrl, isNull);
  });
}
