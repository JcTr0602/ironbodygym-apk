/// 1.50 (A3b-23): `ingresosSemanaPorEntrenador` restaba
/// Duration(days: 6) al instante de pared; sus hermanas usan
/// sumarDiasIso (aritmética de calendario UTC, inmune al
/// DST). La ventana [hoy-6, hoy] incluye el día límite y
/// excluye el de hace 7.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('ventana semanal por calendario: entra hoy-6, no hoy-7',
      () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    final db = await LocalDb.instance.db;
    const tid = 777;
    final hoy = hoyHabanaIso();
    var seq = 13100;
    Future<void> diario(int id, String fecha, double total) async {
      await db.insert('pagos_diarios', {
        'id': id,
        'data': jsonEncode({
          'id': id,
          'registrado_por': tid,
          'total': total,
          'fecha': fecha,
        }),
        'sync_seq': seq++,
      });
    }

    await diario(1, sumarDiasIso(hoy, -6), 100);
    await diario(2, sumarDiasIso(hoy, -7), 900);
    await diario(3, hoy, 50);

    expect(await ingresosSemanaPorEntrenador(tid), 150);
    await db.close();
  });
}
