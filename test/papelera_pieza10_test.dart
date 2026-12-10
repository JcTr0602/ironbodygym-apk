/// 1.40 · Papelera, pieza 10 (Papelera usable):
///
/// - (a) El buscador encuentra a un inactivo por su columna
///   `movil` aunque `telefono` esté vacío (antes solo buscaba
///   nombre, carnet y `telefono`).
/// - (b) El botón «Recuperar» cumple el suelo táctil de la
///   casa: altura efectiva ≥ 48 dp en la pantalla real de
///   Papelera a viewport de teléfono (420×800).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/papelera.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  Future<void> montarPapelera(WidgetTester tester) async {
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: PapeleraScreen()));
    await jornadaDrenar(tester, vueltas: 12);
  }

  testWidgets(
      'pieza 10a · el buscador encuentra por `movil` a un inactivo '
      'con `telefono` vacío', (tester) async {
    await jornadaPreparar(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('clientes', 801, {
        'id': 801,
        'nombre': 'Solo Movil Papelera',
        'estado': 'inactivo',
        'carnet': '90010100801',
        'telefono': '',
        'movil': '5312-3456',
        'pagado_hasta': '2026-10-01',
      }, 1);
      await LocalDb.instance.upsertMirror('clientes', 802, {
        'id': 802,
        'nombre': 'Otro Inactivo Papelera',
        'estado': 'inactivo',
        'carnet': '90010100802',
        'telefono': '58998877',
        'movil': '',
        'pagado_hasta': '2026-10-01',
      }, 1);
    });
    await montarPapelera(tester);
    await jornadaEsperar(tester, find.text('Solo Movil Papelera'));
    expect(find.text('Otro Inactivo Papelera'), findsOneWidget);

    // Buscar por el número que vive SOLO en `movil`, tecleado
    // sin guiones: la normalización es la misma que `telefono`.
    await tester.enterText(find.byType(TextField), '53123456');
    await jornadaDrenar(tester, vueltas: 6);
    expect(find.text('Solo Movil Papelera'), findsOneWidget,
        reason: 'el inactivo con el número solo en `movil` debe '
            'aparecer al buscar ese número');
    expect(find.text('Otro Inactivo Papelera'), findsNothing);
    expect(tester.takeException(), isNull);
    await jornadaCerrarCascara(tester);
  });

  testWidgets(
      'pieza 10b · «Recuperar» mide ≥48 dp de alto efectivo en '
      'la Papelera real a 420×800', (tester) async {
    await jornadaPreparar(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('clientes', 803, {
        'id': 803,
        'nombre': 'Suelo Tactil Papelera',
        'estado': 'inactivo',
        'carnet': '90010100803',
        'telefono': '58110003',
        'pagado_hasta': '2026-10-01',
      }, 1);
    });
    await montarPapelera(tester);
    await jornadaEsperar(tester, find.text('Recuperar'));
    // F2G-24: «Recuperar» subió de peso (FilledButton tonal,
    // la acción principal de la fila) — el contrato mide el
    // botón por su clase base común, no por TextButton.
    final boton = find.ancestor(
        of: find.text('Recuperar'),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
    expect(boton, findsOneWidget);
    final alto = tester.getSize(boton).height;
    expect(alto, greaterThanOrEqualTo(48.0),
        reason: 'suelo táctil de la casa: «Recuperar» debe medir '
            '≥48 dp de alto (medido: $alto)');
    expect(tester.takeException(), isNull);
    await jornadaCerrarCascara(tester);
  });
}
