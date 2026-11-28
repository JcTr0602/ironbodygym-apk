/// ANUNCIOS J-05 — conteos agregados por anuncio en el
/// panel («Visto por X clientes · Y invitados · cerrado
/// por Z») cuando el servidor los expone; sin las
/// claves, la tarjeta no muestra nada.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  test('J-05 · parse de conteos directos y anidados', () {
    final directos = parseAnunciosAdmin({
      'ok': true,
      'anuncios': [
        filaAnuncio(extra: const {
          'vistos_clientes': 30,
          'vistos_invitados': 5,
          'cerrados': 4,
        }),
      ],
    }).single;
    expect(directos.vistosClientes, 30);
    expect(directos.vistosInvitados, 5);
    expect(directos.cerrados, 4);

    final anidados = parseAnunciosAdmin({
      'ok': true,
      'anuncios': [
        filaAnuncio(extra: const {
          'conteos': {'clientes': 3, 'invitados': 2, 'cerrados': 1},
        }),
      ],
    }).single;
    expect(anidados.vistosClientes, 3);
    expect(anidados.cerrados, 1);

    final sin = parseAnunciosAdmin({
      'ok': true,
      'anuncios': [filaAnuncio()],
    }).single;
    expect(sin.vistosClientes, isNull);
    expect(sin.cerrados, isNull);
  });

  testWidgets('J-05 · la tarjeta pinta los conteos solo si vienen',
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
                id: 1,
                titulo: 'Con conteos',
                extra: const {
                  'vistos_clientes': 30,
                  'vistos_invitados': 5,
                  'cerrados': 4,
                }),
            filaAnuncio(id: 2, titulo: 'Sin conteos'),
          ],
        },
        guardarAnuncio: (_) async => const {'ok': true},
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [],
      ),
    ));
    await asentarHastaAnuncios(
        tester,
        () => find
            .text('Visto por 30 clientes · 5 invitados · cerrado por 4')
            .evaluate()
            .isNotEmpty);
    expect(find.textContaining('Visto por'), findsOneWidget);
  });
}
