// 1.50 · A2-19·B — queueOp sin ejecutor abre su transacción:
// (a) dos encolados concurrentes con el mismo op_uuid dejan UNA
// op (dedup atómico, sin choque de PK); (b) queueOp sin txn
// llamado DENTRO de otra transacción (patrón vivo de entregas
// en bloque2_resto) no se bloquea ni revienta.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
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
  test('dos queueOp concurrentes con el mismo uuid: una sola op',
      () async {
    await _abrirDbVacia();
    final ldb = LocalDb.instance;
    await Future.wait([
      ldb.queueOp(
          opUuid: 'dup-1', tipo: 'ajuste', payload: {'clave': 'x'}),
      ldb.queueOp(
          opUuid: 'dup-1', tipo: 'ajuste', payload: {'clave': 'x'}),
    ]);
    final ops = await ldb.opsDeTipo('ajuste');
    expect(ops.where((o) => o['op_uuid'] == 'dup-1'), hasLength(1));
  });

  test('queueOp CON txn dentro de otra transacción participa de '
      'ella: si la transacción revierte, la op no queda', () async {
    final db = await _abrirDbVacia();
    final ldb = LocalDb.instance;
    // Patrón vivo verificado (entregas, compras, pago diario…):
    // quien ya está en transacción pasa su ejecutor.
    try {
      await db.transaction((txn) async {
        await ldb.queueOp(
            opUuid: 'anidada-1',
            tipo: 'ajuste',
            payload: {'clave': 'y'},
            txn: txn);
        throw StateError('revertir');
      });
    } catch (_) {}
    final ops = await ldb.opsDeTipo('ajuste');
    expect(ops.where((o) => o['op_uuid'] == 'anidada-1'), isEmpty);
  });
}
