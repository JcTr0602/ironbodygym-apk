/// ANUNCIOS RECONCILIA (Gestión) P-16 — el filtro
/// Activos/Histórico del panel pide al servidor el
/// p_filtro del contrato SQL final de
/// admin_anuncios_listar(p_filtro, p_limite):
/// 'activos' al abrir e 'historico' al tocar el chip
/// (y la carga real manda esos parámetros a la RPC).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  test('RECONCILIA · la carga real manda p_filtro/p_limite a la RPC',
      () {
    final fuente =
        File('lib/ui/panel_anuncios.dart').readAsStringSync();
    expect(fuente, contains("'p_filtro': filtro"));
    expect(fuente, contains("'p_limite': null"));
    expect(fuente, contains("_recargarConFiltro('activos')"));
    expect(fuente, contains("_recargarConFiltro('historico')"));
  });

  testWidgets('RECONCILIA · abrir pide activos y el chip Histórico '
      'pide historico', (tester) async {
    final pedidos = <String>[];
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnunciosConFiltro: (filtro) async {
          pedidos.add(filtro);
          return {
            'ok': true,
            'filtro': filtro,
            'anuncios': [
              if (filtro == 'activos')
                filaAnuncio(id: 1, titulo: 'Vigente')
              else
                filaAnuncio(id: 2, titulo: 'Retirado', activo: false),
            ],
          };
        },
        guardarAnuncio: (_) async => const {'ok': true},
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [],
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Vigente').evaluate().isNotEmpty);
    expect(pedidos, ['activos']);
    await tester.tap(find.text('Histórico'));
    await asentarHastaAnuncios(
        tester, () => find.text('Retirado').evaluate().isNotEmpty);
    expect(pedidos, ['activos', 'historico']);
    expect(find.text('Vigente'), findsNothing);
    // Y de vuelta: el chip Activos pide 'activos' otra vez.
    await tester.tap(find.text('Activos'));
    await asentarHastaAnuncios(
        tester, () => find.text('Vigente').evaluate().isNotEmpty);
    expect(pedidos, ['activos', 'historico', 'activos']);
  });
}
