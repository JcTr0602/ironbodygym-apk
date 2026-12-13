// 1.50 A5a-36: dos predicados de tarifa, separados y con nombre.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tarifa_especial.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('anti-siembra ve la semilla física; la fusión la subordina', () async {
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
      'id': kSeedTarifaKevin,
      'cliente_id': 70,
      'nombre': 'Kevin 1000',
      'monto_efectivo': 1000.0,
      'periodo': 'mensual',
      'vigente_desde': '2026-10-01',
      'motivo': 'semilla',
      'activa': 1,
      'historial': '[]',
      'creada_ts': '2026-12-10T10:00:00-04:00',
      'actualizada_ts': '2026-12-10T10:00:00-04:00',
    });
    expect(await tieneRegistroTarifaAntiSiembra(70), isTrue);
    expect(await tieneAlgunRegistroTarifa(70), isTrue);
    expect(await tieneRegistroTarifaAntiSiembra(999), isFalse);
    // La fusión (predicado visible) subordina la semilla
    // cuando el espejo ya habló de SU cliente sin ella.
    final fusion = fusionarTarifasEspeciales([
      {
        'id': kSeedTarifaKevin,
        'cliente_id': 70,
        'activa': 1,
        'actualizada_ts': '2026-12-10T10:00:00-04:00',
      }
    ], [
      {
        'id': 'srv_otra',
        'cliente_id': 70,
        'activa': 1,
        'actualizada_ts': '2026-12-01T10:00:00-04:00',
      }
    ]);
    expect(fusion.map((f) => f['id']), isNot(contains(kSeedTarifaKevin)));
  });
}
