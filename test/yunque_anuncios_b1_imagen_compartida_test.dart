/// YUNQUE 1.40 · B-1 — borrar un anuncio cuya foto está
/// COMPARTIDA con otro anuncio vivo no borra el objeto
/// del bucket.
///
/// Defecto confirmado por el Yunque (clúster B): Duplicar
/// crea el anuncio nuevo apuntando al MISMO `imagenPath`
/// que el original, y `_borrar` borraba el objeto del
/// bucket incondicionalmente tras borrar la fila: el
/// anuncio superviviente quedaba con su `imagen_path`
/// apuntando a un objeto inexistente y su foto dejaba de
/// cargar en Clientes y en el propio panel. La guarda: el
/// objeto solo se borra cuando ningún otro anuncio de la
/// lista lo referencia (y sí se borra cuando el anuncio
/// era el único que lo referenciaba).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/imagen_anuncio.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

Future<List<String>> montarYBarrarPrimero(
  WidgetTester tester, {
  required List<Map<String, dynamic>> filas,
}) async {
  final imagenesBorradas = <String>[];
  await fijarSesionDuenoAnuncios(tester);
  await tester.pumpWidget(MaterialApp(
    home: PanelAnunciosScreen(
      leerCopia: () async => null,
      guardarCopia: (_) async {},
      cargarAnuncios: () async =>
          {'ok': true, 'anuncios': List.of(filas)},
      guardarAnuncio: (_) async => const {'ok': true},
      borrarAnuncio: (id) async {
        filas.removeWhere((f) => f['id'] == id);
        return const {'ok': true};
      },
      borrarImagenAnuncio: (path) async => imagenesBorradas.add(path),
      buscarClientes: () async => const [],
    ),
  ));
  await asentarHastaAnuncios(tester,
      () => find.byTooltip('Borrar anuncio').evaluate().isNotEmpty);
  await tester.tap(find.byTooltip('Borrar anuncio').first);
  await asentarHastaAnuncios(
      tester, () => find.text('Borrar').evaluate().isNotEmpty);
  await tester.tap(find.text('Borrar'));
  // La fila desaparece de la fuente y el panel recarga.
  await asentarHastaAnuncios(tester, () => filas.length < 2);
  await tester.pump(const Duration(seconds: 1));
  return imagenesBorradas;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  testWidgets('B-1: con un hermano vivo que comparte la foto, '
      'el objeto NO se borra', (tester) async {
    final borradas = await montarYBarrarPrimero(tester, filas: [
      filaAnuncio(
          id: 7,
          titulo: 'Original',
          extra: const {'imagen_path': 'anuncio-123.webp'}),
      filaAnuncio(
          id: 8,
          titulo: 'Copia',
          extra: const {'imagen_path': 'anuncio-123.webp'}),
    ]);
    expect(borradas, isEmpty,
        reason: 'la copia viva comparte el objeto: borrarlo '
            'la dejaría sin foto');
  });

  testWidgets('B-1: si el anuncio era el ÚNICO con esa foto, '
      'el objeto SÍ se borra', (tester) async {
    final borradas = await montarYBarrarPrimero(tester, filas: [
      filaAnuncio(
          id: 7,
          titulo: 'Único',
          extra: const {'imagen_path': 'anuncio-123.webp'}),
      filaAnuncio(id: 8, titulo: 'Sin foto'),
    ]);
    expect(borradas, ['anuncio-123.webp']);
  });

  test('B-1: la comparación es por ruta en el bucket '
      '(path del contrato ≡ URL pública vieja)', () {
    const urlVieja = 'https://mjttljkfzntwnzgwjnkk.supabase.co'
        '/storage/v1/object/public/anuncios-imagenes/anuncio-123.webp';
    expect(
        imagenAnuncioCompartida(['anuncio-123.webp'], urlVieja),
        isTrue);
    expect(
        imagenAnuncioCompartida([urlVieja], 'anuncio-123.webp'),
        isTrue);
    expect(
        imagenAnuncioCompartida(['anuncio-999.webp'], urlVieja),
        isFalse);
    expect(imagenAnuncioCompartida([null, ''], urlVieja),
        isFalse);
    expect(imagenAnuncioCompartida(const [], urlVieja), isFalse);
    expect(rutaObjetoImagenAnuncio(urlVieja), 'anuncio-123.webp');
    expect(rutaObjetoImagenAnuncio('anuncio-123.webp'),
        'anuncio-123.webp');
  });
}
