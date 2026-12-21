// 1.50 · A2-20·B — bumpOp: incremento atómico en SQL dentro
// de transacción (sin incrementos perdidos entre ciclos).
//
// 1.53 (D7-2): el caso se ejerce con un error CON contacto
// (HTTP 500): desde la cura, un fallo de transporte sin
// respuesta no quema el contador y este test dejaría de
// medir el incremento que le da nombre.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return LocalDb.instance.db;
}

void main() {
  test('B: dos bumpOp concurrentes suman DOS intentos', () async {
    final db = await _abrirDbVacia();
    final ldb = LocalDb.instance;
    await db.insert('ops_queue', {
      'op_uuid': 'op-bump-1',
      'tipo': 'ajuste',
      'payload': '{}',
      'estado': 'pendiente',
      'intentos': 0,
      'creada_ts': '2026-12-01T10:00:00.000',
    });
    await Future.wait([
      ldb.bumpOp('op-bump-1', 'HTTP 500', httpStatus: 500),
      ldb.bumpOp('op-bump-1', 'HTTP 500', httpStatus: 500),
    ]);
    final rows = await db.query('ops_queue',
        columns: ['intentos'], where: 'op_uuid=?', whereArgs: ['op-bump-1']);
    expect(rows.single['intentos'], 2);
  });
}
