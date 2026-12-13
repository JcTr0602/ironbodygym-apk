/// 1.50 A8e-25 (ADJ-150-11, PRIVACIDAD): HistorialVentas
/// deriva «solo mías» de la SESIÓN — un entrenador que abre
/// la pantalla SIN el parámetro (la vía explotable de
/// Actividad) ve solo sus ventas; el dueño ve todo.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/historial_ventas.dart';

import 'jornada_ayudas.dart';

Future<void> _sembrar(WidgetTester tester) async {
  await tester.runAsync(() async {
    await LocalDb.instance.upsertMirror('suplementos', 1, {
      'id': 1,
      'nombre': 'Producto Gabriel',
      'activo': 1,
    }, 1);
    await LocalDb.instance.upsertMirror('suplementos', 2, {
      'id': 2,
      'nombre': 'Producto Dueno',
      'activo': 1,
    }, 1);
    // Venta del entrenador Gabriel (tid 1403501391).
    await LocalDb.instance.upsertMirror('ventas_suplementos', 1, {
      'id': 1,
      'suplemento_id': 1,
      'cliente_id': 5,
      'cantidad': 1,
      'precio': 1000,
      'total': 1000,
      'moneda': 'CUP',
      'fecha': hoyHabanaIso(),
      'vendedor_id': 1403501391,
    }, 1);
    // Venta del dueño (tid 735772141).
    await LocalDb.instance.upsertMirror('ventas_suplementos', 2, {
      'id': 2,
      'suplemento_id': 2,
      'cliente_id': 5,
      'cantidad': 1,
      'precio': 2000,
      'total': 2000,
      'moneda': 'CUP',
      'fecha': hoyHabanaIso(),
      'vendedor_id': 735772141,
    }, 1);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('entrenador sin parámetro: solo ve sus ventas',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    await _sembrar(tester);
    // SIN soloMias: la vía que antes abría todo el historial.
    await tester.pumpWidget(
        const MaterialApp(home: HistorialVentasScreen()));
    await jornadaDrenar(tester, vueltas: 12);
    expect(find.text('Mis ventas'), findsOneWidget);
    expect(find.text('Producto Gabriel'), findsWidgets);
    expect(find.text('Producto Dueno'), findsNothing,
        reason: 'la venta del dueño no se ve para el entrenador');
    expect(tester.takeException(), isNull);
  });

  testWidgets('dueño sin parámetro: ve todo el historial',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _sembrar(tester);
    await tester.pumpWidget(
        const MaterialApp(home: HistorialVentasScreen()));
    await jornadaDrenar(tester, vueltas: 12);
    expect(find.text('Ventas de suplementos'), findsOneWidget);
    expect(find.text('Producto Gabriel'), findsWidgets);
    expect(find.text('Producto Dueno'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
