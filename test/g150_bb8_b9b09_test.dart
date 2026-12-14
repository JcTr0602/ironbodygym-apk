/// 1.50 (B9b-09, MATIZADA) — los formularios de captura
/// no se cierran tocando fuera (Paso 1 del cobro y
/// teléfono: lo tecleado se perdía en silencio),
/// showHojaIron expone el onCerrar de HojaAccion y el
/// selector de origen de foto enseña su «Cancelar».
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/dialogo_pago.dart';
import 'package:ironbody_gym/ui/dialogo_telefono.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/hoja_accion.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _bd(WidgetTester tester) async {
  await tester.runAsync(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'test_g150_bb8_b9b09.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    await LocalDb.instance.setMeta(
        'ajustes',
        jsonEncode({
          'mensualidad': 2000,
          'mensualidad_menores': 1500,
          'pago_semanal': 600,
          'pago_quincenal': 1200,
          'transferencia': 5000,
        }));
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_g150_bb8_b9b09.db';

  testWidgets('B9b-09: el Paso 1 no se cierra tocando fuera',
      (tester) async {
    await _bd(tester);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Builder(
        builder: (ctx) => ElevatedButton(
          onPressed: () {
            pagoDialogo(ctx, {
              'id': 10,
              'nombre': 'Cliente 10',
              'estado': 'activo',
              'pagado_hasta': '2027-01-01',
            });
          },
          child: const Text('cobrar'),
        ),
      ),
    ));
    await tester.tap(find.text('cobrar'));
    await tester.pumpAndSettle();
    expect(find.text('Continuar'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Continuar'), findsOneWidget,
        reason: 'tocar fuera no descarta el Paso 1');
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(find.text('Continuar'), findsNothing);
  });

  testWidgets('B9b-09: el teléfono no se cierra tocando fuera',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () =>
                dialogoAgregarTelefono(ctx, clienteId: 10),
            child: const Text('abrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '5819');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Agregar teléfono'), findsOneWidget);
    expect(find.text('5819'), findsOneWidget);
  });

  testWidgets('B9b-09: showHojaIron expone onCerrar',
      (tester) async {
    var cierres = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => showHojaIron<void>(
              ctx,
              titulo: 'Hoja',
              cuerpo: const Text('cuerpo'),
              onCerrar: () => cierres++,
            ),
            child: const Text('hoja'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('hoja'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(cierres, 1);
  });
}
