/// ANUNCIOS J-05 — conteos agregados por anuncio en el
/// panel contra el contrato SQL final: admin_anuncios_listar
/// expone por anuncio la clave `acuses` =
/// {visto_clientes, visto_invitados, descartado_clientes,
/// descartado_invitados} (de la revisión actual) y
/// `publicacion_revision`. Sin esas claves, la tarjeta
/// no muestra la línea.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  test('J-05 · parse del mapa acuses del contrato y de la revisión', () {
    final a = parseAnunciosAdmin({
      'ok': true,
      'anuncios': [
        filaAnuncio(extra: const {
          'publicacion_revision': 3,
          'acuses': {
            'visto_clientes': 30,
            'visto_invitados': 5,
            'descartado_clientes': 3,
            'descartado_invitados': 1,
          },
        }),
      ],
    }).single;
    expect(a.publicacionRevision, 3);
    expect(a.vistoClientes, 30);
    expect(a.vistoInvitados, 5);
    expect(a.descartadoClientes, 3);
    expect(a.descartadoInvitados, 1);

    // La forma supuesta por el carril (claves planas /
    // mapa `conteos`) NO es el contrato: no se lee.
    final viejo = parseAnunciosAdmin({
      'ok': true,
      'anuncios': [
        filaAnuncio(extra: const {
          'vistos_clientes': 30,
          'conteos': {'clientes': 3},
        }),
      ],
    }).single;
    expect(viejo.vistoClientes, isNull);

    final sin = parseAnunciosAdmin({
      'ok': true,
      'anuncios': [filaAnuncio()],
    }).single;
    expect(sin.vistoClientes, isNull);
    expect(sin.descartadoClientes, isNull);
    expect(sin.publicacionRevision, isNull);
  });

  test('J-05 · errores nuevos del contrato traducidos', () {
    for (final codigo in [
      'CATEGORIA_INVALIDA',
      'CTA_INVALIDO',
      'IMAGEN_INVALIDA',
      'FILTRO_INVALIDO',
    ]) {
      final texto = mensajeErrorAnuncio(codigo);
      expect(texto, isNot(contains(codigo)),
          reason: '$codigo no debe mostrarse crudo');
      expect(texto.length, greaterThan(10));
    }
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
                  'publicacion_revision': 1,
                  'acuses': {
                    'visto_clientes': 30,
                    'visto_invitados': 5,
                    'descartado_clientes': 3,
                    'descartado_invitados': 1,
                  },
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
            .text('Visto por 30 clientes · 5 invitados · descartado por 4')
            .evaluate()
            .isNotEmpty);
    expect(find.textContaining('Visto por'), findsOneWidget);
  });
}
