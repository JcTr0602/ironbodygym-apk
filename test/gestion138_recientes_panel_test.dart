/// 1.38 (G12): el bloque «RECIENTES» del Directorio se
/// delimita del listado general.
///
/// Reporte de campo de Jc (2026-11-20): los recientes se
/// pintaban con las mismas tarjetas y el mismo fondo que
/// el directorio, con el rótulo pegado al borde izquierdo:
/// no se sabía dónde terminaban los recientes y dónde
/// empezaba el listado. El bloque ahora es un panel
/// cerrado (superficie hundida + borde + radio) que
/// envuelve el rótulo y EXACTAMENTE a los recientes.
///
/// Arnés: el de ui135_ui06_test.dart (BD FFI + espejo
/// sembrado + recientes en SharedPreferences).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _kPanel = ValueKey('directorio-recientes-panel');

Future<void> _preparar(WidgetTester tester,
    {List<String>? recientes}) async {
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
    await LocalDb.instance.upsertMirror('clientes', 77, {
      'id': 77,
      'nombre': 'Reciente Uno',
      'telefono': '58190077',
      'pagado_hasta': '2027-01-01',
      'estado': 'activo',
      'activo': 1,
    }, 1);
    await LocalDb.instance.upsertMirror('clientes', 78, {
      'id': 78,
      'nombre': 'Otro Cliente',
      'telefono': '58190078',
      'pagado_hasta': '2027-01-01',
      'estado': 'activo',
      'activo': 1,
    }, 1);
    if (recientes != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('directorio_recientes_v1', recientes);
    }
  });
}

Widget _app({required bool oscuro}) => MaterialApp(
      theme: oscuro ? AppTema.oscuro() : AppTema.claro(),
      home: const BuscarScreen(),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'G12: el panel envuelve el rótulo y EXACTAMENTE a los '
      'recientes, a ningún cliente del listado general',
      (tester) async {
    await _preparar(tester, recientes: ['77']);
    await tester.pumpWidget(_app(oscuro: false));
    await tester.pumpAndSettle();

    final panel = find.byKey(_kPanel);
    expect(panel, findsOneWidget);

    // El rótulo vive dentro del panel.
    expect(
        find.descendant(of: panel, matching: find.text('RECIENTES')),
        findsOneWidget);
    // El reciente está dentro; el cliente que solo vive en
    // el listado general, NO.
    expect(
        find.descendant(of: panel, matching: find.text('Reciente Uno')),
        findsOneWidget);
    expect(
        find.descendant(of: panel, matching: find.text('Otro Cliente')),
        findsNothing);
    // Y el del listado general sí se pinta, debajo del panel.
    expect(find.text('Otro Cliente'), findsOneWidget);

    // El panel es un contenedor cerrado: fondo propio,
    // borde y radio, con aire tras él antes del listado.
    final contenedor = tester.widget<Container>(panel);
    final deco = contenedor.decoration! as BoxDecoration;
    expect(deco.color, AppColores.superficieHundidaClaro);
    expect(deco.border, isNotNull);
    expect(deco.borderRadius, isNotNull);
    expect((contenedor.margin! as EdgeInsets).bottom, AppEspacio.lg);

    // Orden físico: el panel queda entero por encima de la
    // primera tarjeta del listado general.
    final panelRect = tester.getRect(panel);
    final tarjetaGeneral = find.ancestor(
        of: find.text('Otro Cliente'), matching: find.byType(Card));
    expect(tester.getRect(tarjetaGeneral).top,
        greaterThanOrEqualTo(panelRect.bottom));
  });

  testWidgets(
      'G12: a 360 dp el rótulo se pinta completo y con su '
      'margen (no pegado al borde), también en oscuro',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await _preparar(tester, recientes: ['77']);
    await tester.pumpWidget(_app(oscuro: true));
    await tester.pumpAndSettle();

    final panel = find.byKey(_kPanel);
    expect(panel, findsOneWidget);
    final contenedor = tester.widget<Container>(panel);
    final deco = contenedor.decoration! as BoxDecoration;
    expect(deco.color, AppColores.superficieHundidaOscuro);
    expect(deco.border, isNotNull);

    final rotulo = find.text('RECIENTES');
    expect(rotulo, findsOneWidget);
    final r = tester.getRect(rotulo);
    // Antes el rótulo nacía en x=0; ahora nace tras el
    // margen del panel y su acolchado, y cabe entero.
    expect(r.left, greaterThanOrEqualTo(AppEspacio.md + AppEspacio.md));
    expect(r.right, lessThanOrEqualTo(360));
    expect(tester.takeException(), isNull);
  });

  testWidgets('G12: sin recientes no hay panel ni rótulo',
      (tester) async {
    await _preparar(tester);
    await tester.pumpWidget(_app(oscuro: false));
    await tester.pumpAndSettle();
    expect(find.byKey(_kPanel), findsNothing);
    expect(find.text('RECIENTES'), findsNothing);
    expect(find.text('Reciente Uno'), findsOneWidget);
  });
}
