/// 1.50 (B9b-11, MATIZADA) — el botón de adjuntar el
/// comprobante va a lo ancho (no a su ancho intrínseco).
/// (Ampliar al tocar la miniatura ya existía desde
/// F2A-15; la fila entera y el icono de zoom son la parte
/// construida en la pieza y se verifican en el banco del
/// cierre: adjuntar exige el selector de fotos real.)
/// Patrón de BD de g150_bb8_b9b03_test.dart.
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

Future<void> _bd(WidgetTester tester) async {
  await tester.runAsync(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'test_g150_bb8_b9b11.db')).delete();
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
  LocalDb.nombreArchivoDbForzado = 'test_g150_bb8_b9b11.db';

  testWidgets('B9b-11: adjuntar a lo ancho', (tester) async {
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
    await tester.tap(find.text('Transferencia'));
    await tester.pumpAndSettle();
    final boton = tester.widget<OutlinedButton>(
        find.widgetWithText(
            OutlinedButton, 'Adjuntar foto del comprobante'));
    final min = boton.style?.minimumSize?.resolve({});
    expect(min?.width, double.infinity);
    expect(min?.height, 48);
    // Y a lo ancho de verdad en pantalla.
    final anchoBoton = tester
        .getSize(find.widgetWithText(
            OutlinedButton, 'Adjuntar foto del comprobante'))
        .width;
    expect(anchoBoton, greaterThan(300));
  });
}
