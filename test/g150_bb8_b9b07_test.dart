/// 1.50 (B9b-07, CONFIRMADA) — el diálogo «Agregar
/// teléfono» vive en la cáscara de la casa (DialogoApp)
/// con los botones de la casa; la validación sigue dentro
/// y lo tecleado no se pierde.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/dialogo_telefono.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  // El diálogo consulta el espejo local (mirrorPorIds):
  // sin factory FFI el flujo moría con «databaseFactory
  // not initialized» (patrón de la casa, cobro_parcial).
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  testWidgets('B9b-07: teléfono en DialogoApp', (tester) async {
    // Espejo local vacío y asentado ANTES de abrir: sin
    // cliente 10 en el espejo, el título es «Agregar
    // teléfono» a secas (S04-48 nombra al cliente cuando
    // lo hay).
    await tester.runAsync(() async {
      final dir = await getDatabasesPath();
      try {
        await File(p.join(dir, 'ironbody.db')).delete();
      } catch (_) {}
      await LocalDb.resetParaTest();
      await LocalDb.instance.db;
    });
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
    // 20×20 T3 · S04-48: el diálogo resuelve el nombre
    // del cliente en el espejo local ANTES de abrir
    // (E/S real FFI): el toque va en zona real para que
    // la lectura complete y el diálogo nazca.
    await tester.runAsync(() async {
      await tester.tap(find.text('abrir'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(find.byType(DialogoApp), findsOneWidget);
    expect(find.text('Agregar teléfono'), findsOneWidget);
    expect(find.widgetWithText(BotonSecundario, 'Cancelar'),
        findsOneWidget);
    expect(find.widgetWithText(BotonPrimario, 'Guardar'),
        findsOneWidget);
    // Número inválido: el error vive dentro del diálogo.
    await tester.enterText(find.byType(TextField), '123');
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Teléfono inválido'),
        findsOneWidget);
    expect(find.byType(DialogoApp), findsOneWidget);
  });
}
