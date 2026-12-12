// 1.50 · A2-16·A — idsCuentasCasa: el plan B JSON solo ante
// «no such column»; cualquier otro fallo de BD se propaga.
import 'dart:convert';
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
  test('sin columna cuenta_casa: cae al JSON del espejo', () async {
    final db = await _abrirDbVacia();
    // BD mínima: tabla clientes SIN la columna dedicada.
    await db.execute('ALTER TABLE clientes RENAME TO clientes_full');
    await db.execute(
        'CREATE TABLE clientes (id INTEGER PRIMARY KEY, data TEXT, sync_seq INTEGER)');
    await db.insert('clientes', {
      'id': 5,
      'data': jsonEncode({'id': 5, 'cuenta_casa': true}),
      'sync_seq': 1,
    });
    await db.insert('clientes', {
      'id': 6,
      'data': jsonEncode({'id': 6}),
      'sync_seq': 2,
    });
    expect(await LocalDb.instance.idsCuentasCasa(), {5});
  });

  test('otro fallo de BD (sin tabla) se propaga, no cae al fallback',
      () async {
    final db = await _abrirDbVacia();
    await db.execute('ALTER TABLE clientes RENAME TO clientes_away');
    await expectLater(
      LocalDb.instance.idsCuentasCasa(),
      throwsA(isA<DatabaseException>()),
    );
  });
}
