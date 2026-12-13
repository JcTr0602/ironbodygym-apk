/// Oleada 6 · A10-16·j — MUERTA: la ficha describía un
/// ciclo _cargar/_cargarDatos/build en Plantillas (la
/// carga disparada desde build). En el código vigente la
/// carga YA vive solo en initState
/// (lib/ui/plantillas_mensaje.dart:44-47), _cargarDatos
/// guarda `mounted` antes de setState y build no invoca
/// ninguna carga (solo los manejadores de eventos:
/// FAB, pull-to-refresh y el menú, que son recargas
/// legítimas tras editar/borrar). Este test FIJA el
/// criterio: tras asentar la carga inicial, reconstruir
/// la pantalla varias veces NO vuelve al estado de
/// carga ni rompe el asentado.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/plantillas_mensaje.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _dbNombre = 'test_oleada6_a10_16j.db';

Future<void> _bdVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  try {
    await File(p.join(dir, _dbNombre)).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = _dbNombre;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (args, events) {}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.llfbandit.app_links/messages'),
            (call) async => null);
    await Supabase.initialize(
        url: 'http://127.0.0.1:9', publishableKey: 'dummy');
  });

  testWidgets('A10-16·j: reconstruir no reinicia la carga de Plantillas',
      (tester) async {
    await tester.runAsync(_bdVacia);
    await tester.pumpWidget(
        const MaterialApp(home: PlantillasScreen()));
    // Asentar la carga inicial (BD vacía -> vacío).
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() =>
          Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('Sin plantillas.').evaluate().isNotEmpty) break;
    }
    expect(find.text('Sin plantillas.'), findsOneWidget);
    // El cruce de estados (AnimatedSwitcher) puede
    // conservar el hijo saliente unos instantes: se deja
    // terminar la transición antes de juzgar.
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Cargando plantillas…'), findsNothing);
    // Reconstrucciones repetidas del mismo árbol: si
    // build disparara la carga, el estado de carga
    // volvería (o el ciclo build->setState no asentaría).
    for (var i = 0; i < 5; i++) {
      await tester.pumpWidget(
          const MaterialApp(home: PlantillasScreen()));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Cargando plantillas…'), findsNothing,
          reason: 'la reconstrucción $i reinició la carga');
      expect(find.text('Sin plantillas.'), findsOneWidget);
    }
  });
}
