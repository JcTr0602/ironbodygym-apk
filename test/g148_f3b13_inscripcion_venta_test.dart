/// Gestión 1.48 · F3B-13 — Inscripción con venta: recibo
/// en la misma pantalla, sin modal.
///
/// Contrato nuevo (ADJ_F3_AREA §2): el paso «Revisar» no
/// es un diálogo — la propia pantalla enseña el recibo
/// (mensualidad y suplemento con sus importes, total
/// héroe y método una sola vez) y, si hay posible
/// duplicado, su aviso va ENTRE el resumen y los botones
/// con la acción prudente («Volver y revisar») antes que
/// la irreversible («Confirmar inscripción + venta»).
///
/// Arnés: el del Yunque X3 (BD ffi real, permisos en
/// caché, suplemento sembrado en el espejo).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/permisos_entrenador.dart';
import 'package:ironbody_gym/ui/venta_suplemento_inscripcion.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void _mockAppLinks() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockStreamHandler(
          const EventChannel('com.llfbandit.app_links/events'),
          MockStreamHandler.inline(onListen: (args, events) {}));
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.app_links/messages'),
          (call) async => null);
}

Future<void> _preparar(WidgetTester tester) async {
  _mockAppLinks();
  SharedPreferences.setMockInitialValues({
    'cache_permisos_entrenador_json@': jsonEncode({
      'can_vender_suplementos': true,
      'can_inscribir_clientes': true,
    }),
    'cache_entrenador_activo@': true,
    'cache_entrenador_habilitado@': true,
  });
  await tester.runAsync(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    await LocalDb.instance.upsertMirror('suplementos', 5, {
      'id': 5,
      'nombre': 'Proteína X',
      'stock': 10,
      'precio': 100,
    }, 1);
    PermisosEntrenador().limpiar();
    await PermisosEntrenador().cargar();
    expect(PermisosEntrenador().canVenderSuplementos, isTrue);
    expect(PermisosEntrenador().canInscribirClientes, isTrue);
  });
}

Future<void> _esperar(WidgetTester tester, Finder buscador) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump();
    if (buscador.evaluate().isNotEmpty) return;
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
  }
  await tester.pump();
}

Future<void> _montar(WidgetTester tester, String nombre) async {
  await tester.pumpWidget(const MaterialApp(
    home: VentaSuplementoInscripcionScreen(
      suplemento: {
        'id': 5,
        'nombre': 'Proteína X',
        'stock': 10,
        'precio': 100,
      },
      cantidad: 1,
      precio: 100,
      moneda: 'CUP',
      precioOficial: 100,
    ),
  ));
  await tester.pump();
  await tester.enterText(find.byType(TextField).first, nombre);
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'F3B-13: «Revisar» enseña el recibo en la pantalla '
      '(sin diálogo) y confirmar encola la op compuesta',
      (tester) async {
    await _preparar(tester);
    await _montar(tester, 'Cliente Revisión');

    await tester.runAsync(() async {
      await tester.tap(find.text('Revisar la inscripción + venta'));
    });
    // El recibo vive en la PANTALLA: sin Dialog abierto.
    await _esperar(tester, find.text('Total a cobrar ahora'));
    expect(find.byType(Dialog), findsNothing,
        reason: 'la revisión no es un modal');
    expect(find.text('Mensualidad inicial'), findsWidgets);
    expect(find.text('Confirmar inscripción + venta'), findsOneWidget,
        reason: 'la confirmación es el primario del paso');

    await tester.runAsync(() async {
      await tester.tap(find.text('Confirmar inscripción + venta'));
    });
    await _esperar(tester, find.text('Inscripción en cola'));
    await tester.tap(find.text('Entendido'));
    await tester.pump();

    await tester.runAsync(() async {
      final db = await LocalDb.instance.db;
      final ops = await db.query('ops_queue',
          where: 'tipo = ?',
          whereArgs: ['inscripcion_venta_suplemento']);
      expect(ops.length, 1,
          reason: 'una sola op compuesta, como siempre');
      final rows = await db.query('suplementos',
          columns: ['data'], where: 'id = ?', whereArgs: [5]);
      final stock = ((jsonDecode(rows.first['data'] as String)
              as Map<String, dynamic>)['stock'] as num)
          .toInt();
      expect(stock, 9, reason: 'el stock se descuenta una vez');
    });
  });
}
