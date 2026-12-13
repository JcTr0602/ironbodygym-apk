// 1.50 A5a-23: fusión de tarifas en modo estricto para el cobro.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tarifa_especial.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('sin espejo legible: no estricto devuelve local; estricto LANZA',
      () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    final db = await LocalDb.instance.db;
    await db.insert('tarifa_especial', {
      'id': 'esp_a5a23',
      'cliente_id': 70,
      'nombre': 'Kevin 1000',
      'monto_efectivo': 1000.0,
      'periodo': 'mensual',
      'vigente_desde': '2026-12-01',
      'motivo': 'pactada',
      'activa': 1,
      'historial': '[]',
      'creada_ts': '2026-12-10T10:00:00-04:00',
      'actualizada_ts': '2026-12-10T10:00:00-04:00',
    });
    // El espejo ilegible/ausente es el escenario del hallazgo.
    await db.execute('DROP TABLE IF EXISTS espejo_tarifas_especiales');
    final suaves = await tarifasDeCliente(70);
    expect(suaves.length, 1);
    await expectLater(tarifasDeCliente(70, estricto: true), throwsA(anything));
  });
}
