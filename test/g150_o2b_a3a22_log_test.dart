/// 1.50 (A3a-22, ACOTADA por ADJ-150-08): solo se añade el
/// log del patrón B-07 en contribucionLibroC1 y pagosDe; la
/// degradación NO cambia. Este test fija el comportamiento:
/// la fila ilegible se salta y las legibles se devuelven.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('pagosDe salta la fila ilegible y devuelve las demás; '
      'contribucionLibroC1 sin entregas sigue en 0', () async {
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
    await db.insert('pagos', {
      'id': 81,
      'data': '{esto no es json',
      'sync_seq': 8100,
      'cliente_id': 7,
    });
    await db.insert('pagos', {
      'id': 82,
      'data': jsonEncode({
        'id': 82,
        'cliente_id': 7,
        'monto': 2000,
        'fecha': '2026-11-05',
      }),
      'sync_seq': 8101,
      'cliente_id': 7,
    });

    final pagos = await pagosDe(7);
    expect(pagos.map((x) => x['id']), [82]);
    expect(await contribucionLibroC1(777), 0);
    await db.close();
  });
}
