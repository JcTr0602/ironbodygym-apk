// 1.50 · A10-35·n — MUERTA con evidencia: el criterio
// de la ficha (guarda mounted y cierre de _cargando en
// finally en el detalle de incidencia) YA vive en el
// código: la base 657a1ef0 traía el try/finally con
// mounted en _cargar y el setState final guardado en
// _cargarDatos, y A10-24·n (esta misma línea) añadió la
// guarda de generación. Este test fija el criterio:
// la carga resuelve (sin spinner eterno) con la
// incidencia presente y con una ausente.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/incidencias/detalle_incidencia.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _pumps(WidgetTester tester, int n) async {
  for (var i = 0; i < n; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = 'test_g150_a10_35n.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('g150_35n_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (_, __) {}));
    final db = await LocalDb.instance.db;
    await db.insert('incidencias_local', {
      'id': 'inc-35n',
      'descripcion': 'Puerta que no cierra',
      'estado': 'pendiente',
      'prioridad': 'alta',
      'creada_por': 'Jc',
      'creada_en': '2026-12-01T09:00:00.000-05:00',
      'sync_estado': 'synced',
    });
  });

  testWidgets('con incidencia: la carga resuelve y pinta el detalle',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: DetalleIncidenciaScreen(incidenciaId: 'inc-35n')));
    var pinto = false;
    for (var i = 0; i < 40 && !pinto; i++) {
      await _pumps(tester, 2);
      pinto = find.text('Puerta que no cierra').evaluate().isNotEmpty;
    }
    expect(pinto, isTrue,
        reason: 'el detalle carga y el spinner se cierra');
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sin incidencia: «No encontrada», sin spinner eterno',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: DetalleIncidenciaScreen(incidenciaId: 'no-existe')));
    var pinto = false;
    for (var i = 0; i < 40 && !pinto; i++) {
      await _pumps(tester, 2);
      pinto = find.text('No encontrada').evaluate().isNotEmpty;
    }
    expect(pinto, isTrue,
        reason: 'la carga cierra también sin fila: no hay '
            'spinner eterno');
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
