/// ANUNCIOS J-01 — fijado (máx 1) y categoría: el modelo
/// los parsea como campos opcionales, el editor los
/// ofrece (con aviso si ya hay otro fijado) y la tarjeta
/// los muestra. Sin las claves en la fila (servidor sin
/// el SQL), todo queda neutro.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  test('J-01 · parse de fijado/categoría y degradación sin claves',
      () {
    final con = parseAnunciosAdmin({
      'ok': true,
      'anuncios': [
        filaAnuncio(extra: const {'fijado': true, 'categoria': 'oferta'}),
      ],
    }).single;
    expect(con.fijado, isTrue);
    expect(con.categoria, 'oferta');
    expect(con.traeCamposNuevos, isTrue);

    final sin = parseAnunciosAdmin({
      'ok': true,
      'anuncios': [filaAnuncio()],
    }).single;
    expect(sin.fijado, isFalse);
    expect(sin.categoria, isNull);
    expect(sin.traeCamposNuevos, isFalse);
  });

  testWidgets('J-01 · la tarjeta muestra Fijado y la categoría; el '
      'editor avisa del otro fijado y captura ambos campos',
      (tester) async {
    DatosAnuncio? capturado;
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async => {
          'ok': true,
          'anuncios': [
            filaAnuncio(
                id: 1,
                titulo: 'El fijado actual',
                extra: const {'fijado': true, 'categoria': 'urgente'}),
            filaAnuncio(id: 2, titulo: 'El otro'),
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
        tester, () => find.text('Fijado').evaluate().isNotEmpty);
    expect(find.text('Urgente'), findsWidgets);
    // Editar el otro y fijarlo: avisa que se lo quita al
    // actual. (La 2ª tarjeta queda bajo el pliegue del
    // viewport de test: se invoca la acción del botón.)
    final botonesEditar = tester.widgetList<FilledButton>(
        find.ancestor(
            of: find.text('Editar'),
            matching: find.byType(FilledButton)));
    botonesEditar.last.onPressed!();
    await tester.pump(const Duration(milliseconds: 300));
    await asentarHastaAnuncios(tester,
        () => find.text('Fijado arriba').evaluate().isNotEmpty);
    // ensureVisible no se lleva bien con el scroll del
    // diálogo en este entorno: se invocan las acciones.
    final interruptorFijado = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Fijado arriba'));
    interruptorFijado.onChanged!(true);
    await asentarHastaAnuncios(
        tester,
        () => find
            .textContaining('el fijado pasa a ser este')
            .evaluate()
            .isNotEmpty);
    final chipOferta = tester
        .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Oferta'));
    chipOferta.onSelected!(true);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => capturado != null);
    expect(capturado!.fijado, isTrue);
    expect(capturado!.categoria, 'oferta');
    expect(capturado!.usaCamposNuevos, isTrue);
  });
}
