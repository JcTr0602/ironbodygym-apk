/// OLEADA 6 · A10-08·d — CIERRE MUERTA con evidencia: la
/// ficha (árbol 1.48) pedía limitar el FadeEntrada de las
/// filas de Buscar a su primera aparición (al salir y
/// volver por scroll se reanimaban). En el árbol actual
/// eso YA vive (136-603): el itemBuilder del SliverList
/// envuelve la fila en FadeEntrada SOLO la primera vez
/// que su id aparece (`_idsAnimados`); después devuelve la
/// fila pelada con su clave estable. Este test lo fija:
/// tras bajar y volver a subir, las filas ya vistas no
/// vuelven a montar FadeEntrada.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/pilar_clientes.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

Future<void> _sembrar(WidgetTester tester) async {
  const canalEventos = EventChannel('com.llfbandit.app_links/events');
  const canalMensajes = MethodChannel('com.llfbandit.app_links/messages');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockStreamHandler(
          canalEventos, MockStreamHandler.inline(onListen: (_, __) {}));
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(canalMensajes, (_) async => null);
  await tester.runAsync(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    final hoy = ahoraHabana();
    for (var i = 1; i <= 24; i++) {
      await LocalDb.instance.upsertMirror('clientes', i, {
        'id': i,
        'nombre': 'Cliente Animado $i',
        'telefono': '581900${i.toString().padLeft(2, '0')}',
        'pagado_hasta': _iso(hoy.add(const Duration(days: 30))),
        'estado': 'activo',
        'activo': 1,
      }, 1);
    }
  });
}

Future<void> _drenar(WidgetTester tester, {int vueltas = 8}) async {
  for (var i = 0; i < vueltas; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('A10-08·d · una fila ya vista no se reanima al volver '
      'por scroll', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sembrar(tester);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.oscuro(),
      home: const Scaffold(body: PilarClientes(esDueno: true)),
    ));
    await _drenar(tester);
    // Buscar «animado»: la lista de resultados sale.
    await tester.enterText(
        find.descendant(
            of: find.byType(BuscarScreen),
            matching: find.byType(TextField).first),
        'animado');
    await _drenar(tester);
    expect(
        find.descendant(
            of: find.byType(BuscarScreen),
            matching: find.text('Cliente Animado 1')),
        findsWidgets);
    // Bajar hasta el final y volver arriba.
    final lista = find
        .descendant(
            of: find.byType(BuscarScreen),
            matching: find.byType(Scrollable))
        .last;
    await tester.fling(lista, const Offset(0, -3000), 4000);
    await _drenar(tester, vueltas: 4);
    await tester.fling(lista, const Offset(0, 3000), 4000);
    await _drenar(tester, vueltas: 4);
    expect(
        find.descendant(
            of: find.byType(BuscarScreen),
            matching: find.text('Cliente Animado 1')),
        findsWidgets);
    final fila1 = find.byKey(const ValueKey('buscar-fila-1'));
    expect(fila1, findsOneWidget);
    expect(
        find.descendant(of: fila1, matching: find.byType(FadeEntrada)),
        findsNothing,
        reason: 'la fila 1 ya apareció: al volver no monta '
            'otro FadeEntrada');
  });
}
