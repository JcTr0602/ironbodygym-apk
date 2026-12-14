/// 1.50 (B9b-03, MATIZADA) — con un solo método de pago
/// aceptado, el Paso 1 no pinta un ChoiceChip solitario
/// «elegido» (una elección que no existe): dice el método
/// único como dato fijo. Patrón de BD de
/// g149_a5a20_dialogo_pago_test.dart.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/dialogo_pago.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _bdSoloTransferencia(WidgetTester tester) async {
  await tester.runAsync(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'test_g150_bb8_b9b03.db')).delete();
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
          'metodos_aceptados': ['transferencia'],
        }));
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_g150_bb8_b9b03.db';

  testWidgets('B9b-03: método único sin chip de elección',
      (tester) async {
    await _bdSoloTransferencia(tester);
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
    expect(find.text('Transferencia (único método aceptado)'),
        findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('Continuar'), findsOneWidget);
  });
}
