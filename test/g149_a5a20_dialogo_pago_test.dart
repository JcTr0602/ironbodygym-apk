/// 1.49 (A5a-20 · CRÍTICA confirmada): una tarifa
/// especial con monto inválido en el espejo (0 en
/// efectivo) hacía EXPLOTAR el diálogo de cobro dentro
/// del build — el motor lanza PrecioNoDisponible y ni
/// `actual()` ni `montoEtiqueta()` lo capturaban: el
/// cliente quedaba incobrable por la vía normal tras
/// una pantalla de error.
///
/// Contrato nuevo: el diálogo se BLOQUEA y lo dice en
/// llano (lo que P-GES-02 promete), sin botón Continuar
/// y sin excepción. Patrón de BD copiado de
/// delta_argon_dialogo_test.dart.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/dialogo_pago.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _bdConEspecialInvalida(WidgetTester tester) async {
  await tester.runAsync(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'test_g149_a5a20.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    // Ajustes mínimos para que el embudo de cobro abra
    // (P-GES-02: sin tarifa de transferencia vigente el
    // diálogo ni siquiera abre — no es el bloqueo bajo
    // prueba aquí).
    await LocalDb.instance
        .setMeta('ajustes', jsonEncode({'transferencia': 5000}));
    // La especial del cliente 10, activa y mensual, con
    // el importe en efectivo EN CERO (el dato inválido
    // del escenario de campo) y el de transferencia
    // válido: basta un método inválido para el bloqueo.
    await LocalDb.instance.upsertMirror('espejo_tarifas_especiales', 900, {
      'id': 900,
      'cliente_id': 10,
      'activa': 1,
      'periodo': 'mensual',
      'monto_efectivo': 0,
      'monto_transferencia': 2000,
    }, 1);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_g149_a5a20.db';

  testWidgets('A5a-20: especial inválida → el diálogo de '
      'cobro se bloquea con el motivo, no explota',
      (tester) async {
    await _bdConEspecialInvalida(tester);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => ElevatedButton(
          onPressed: () {
            pagoDialogo(ctx, {
              'id': 10,
              'nombre': 'Cliente 10',
              'estado': 'activo',
            });
          },
          child: const Text('cobrar'),
        ),
      ),
    ));
    await tester.tap(find.text('cobrar'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull,
        reason: 'el build no puede lanzar PrecioNoDisponible');
    expect(
        find.textContaining('La tarifa especial de este cliente '
            'no es válida'),
        findsOneWidget);
    expect(find.text('Continuar'), findsNothing,
        reason: 'bloqueado: no hay vía de cobro en este estado');
    expect(find.text('Cerrar'), findsOneWidget);
    // Drenaje de teardown (deuda cat. 10): las cargas en
    // paralelo del diálogo arman temporizadores de un
    // disparo que en producción disparan y mueren; el
    // arnés debe avanzarlos antes de desmontar el árbol
    // o el invariante «A Timer is still pending» tapa el
    // verde del cuerpo (que ya pasó).
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
  });
}
