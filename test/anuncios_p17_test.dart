/// ANUNCIOS P-17 — textos y fechas honestos del editor:
/// ayuda del filtro según el modo, «Quitar» libera la
/// ventana inválida y una ventana ya vencida avisa
/// antes de guardar (adjudicación AN-11d + AH-11).
/// ANUNCIOS P1 (adjudicación 2026-11-30): la nota de
/// re-publicación de P-17 se ELIMINÓ del editor —
/// afirmaba lo contrario del interruptor J-04
/// apagado; manda el interruptor. El primer test lo
/// fija: la nota ya no existe y el interruptor sigue.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

Future<void> _abrirEditor(
  WidgetTester tester, {
  required Map<String, dynamic> fila,
  required Future<Map<String, dynamic>> Function(dynamic) guardar,
  bool historico = false,
}) async {
  await fijarSesionDuenoAnuncios(tester);
  await tester.pumpWidget(MaterialApp(
    home: PanelAnunciosScreen(
      leerCopia: () async => null,
      guardarCopia: (_) async {},
      cargarAnuncios: () async => {
        'ok': true,
        'anuncios': [fila],
      },
      guardarAnuncio: (d) => guardar(d),
      borrarAnuncio: (_) async => const {'ok': true},
      buscarClientes: () async => const [],
    ),
  ));
  if (historico) {
    await asentarHastaAnuncios(tester,
        () => find.widgetWithText(ChoiceChip, 'Histórico').evaluate().isNotEmpty);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Histórico'));
  }
  await asentarHastaAnuncios(
      tester, () => find.text('Editar').evaluate().isNotEmpty);
  await tester.tap(find.text('Editar'));
  await asentarHastaAnuncios(tester,
      () => find.text('Guardar anuncio').evaluate().isNotEmpty);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  testWidgets('P1 · editar SIN fechas ya NO muestra la nota '
      'P-17 y el interruptor J-04 sigue presente',
      (tester) async {
    await _abrirEditor(tester,
        fila: filaAnuncio(), guardar: (_) async => const {'ok': true});
    // La nota heredada afirmaba lo contrario del
    // interruptor apagado: fuera.
    expect(
        find.text('Editar un anuncio lo re-publica para '
            'quien lo había descartado.'),
        findsNothing);
    // Manda J-04: el interruptor y su explicación.
    expect(find.text('Volver a mostrar a quienes ya lo cerraron'),
        findsOneWidget);
    expect(
        find.textContaining('Apagado = quien lo cerró no lo '
            'vuelve a ver'),
        findsOneWidget);
    expect(find.textContaining('Sin fechas: se publica al guardar'),
        findsOneWidget);
  });

  testWidgets('P-17 · la ayuda del filtro de versión sigue al modo',
      (tester) async {
    await _abrirEditor(
        tester,
        fila: filaAnuncio(versionModo: 'menor', version: '1.0'),
        guardar: (_) async => const {'ok': true});
    expect(find.textContaining('una versión anterior a esa'),
        findsWidgets);
  });

  testWidgets('P-17 · «Quitar» libera la ventana inválida y se '
      'puede guardar', (tester) async {
    var guardado = false;
    await _abrirEditor(
      tester,
      fila: filaAnuncio(
          desde: 'no-es-fecha', hasta: '2027-01-01T00:00:00Z'),
      guardar: (_) async {
        guardado = true;
        return const {'ok': true};
      },
    );
    // Bloqueado al abrir.
    await tester.tap(find.text('Guardar anuncio'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(guardado, isFalse);
    // Quitar la fecha válida descarta la ventana entera.
    await tester.ensureVisible(find.text('Quitar').first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Quitar').first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => guardado);
    expect(guardado, isTrue);
  });

  testWidgets('P-17 · ventana ya vencida avisa antes de guardar',
      (tester) async {
    var guardado = false;
    await _abrirEditor(
      tester,
      fila: filaAnuncio(hasta: '2020-01-01T00:00:00Z'),
      historico: true,
      guardar: (_) async {
        guardado = true;
        return const {'ok': true};
      },
    );
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(
        tester,
        () => find
            .textContaining('La ventana elegida ya venció')
            .evaluate()
            .isNotEmpty);
    expect(guardado, isFalse);
    // Segundo toque: confirma y guarda.
    await tester.tap(find.text('Guardar anuncio'));
    await asentarHastaAnuncios(tester, () => guardado);
    expect(guardado, isTrue);
  });
}
