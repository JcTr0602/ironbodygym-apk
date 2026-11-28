/// ANUNCIOS J-10 — el editor AVISA al detectar tablas
/// Markdown o imágenes por enlace en el cuerpo, pero
/// DEJA publicar (aviso no bloqueante).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  test('J-10 · avisosContenidoAnuncio detecta tabla e imagen', () {
    expect(avisosContenidoAnuncio('Texto normal'), isEmpty);
    expect(
      avisosContenidoAnuncio('| A | B |\n|---|---|\n| 1 | 2 |'),
      contains(contains('tabla')),
    );
    expect(
      avisosContenidoAnuncio('Mira ![foto](https://x.cu/a.png)'),
      contains(contains('imagen por enlace')),
    );
    // Una línea con barras sin fila separadora NO es tabla.
    expect(avisosContenidoAnuncio('a | b\nsin separador'), isEmpty);
  });

  testWidgets('J-10 · el aviso se ve antes de guardar y NO bloquea',
      (tester) async {
    var guardado = false;
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async => {
          'ok': true,
          'anuncios': [
            filaAnuncio(
                cuerpo: '| A | B |\n|---|---|\n| 1 | 2 |'),
          ],
        },
        guardarAnuncio: (_) async {
          guardado = true;
          return const {'ok': true};
        },
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [],
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Editar').evaluate().isNotEmpty);
    // La tarjeta con tabla es alta: se invoca la acción.
    final botonEditar = tester.widget<FilledButton>(find.ancestor(
      of: find.text('Editar'),
      matching: find.byType(FilledButton),
    ));
    botonEditar.onPressed!();
    await asentarHastaAnuncios(
        tester,
        () => find
            .textContaining('se verá aplastada')
            .evaluate()
            .isNotEmpty);
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => guardado);
    expect(guardado, isTrue);
  });
}
