// 1.50 (A2-18·A): el camino «sin cambio» de upsertMirror
// recalcula las columnas derivadas — una fila desfasada
// respecto a su propio JSON se repara aunque el dato no
// cambie, y la reparación se cuenta.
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
  test('fila de pagos desfasada: el re-upsert idéntico repara la '
      'columna fecha y lo cuenta', () async {
    final db = await _abrirDbVacia();
    final ldb = LocalDb.instance;
    final data = <String, dynamic>{
      'fecha': '2026-12-01',
      'cliente_id': 42,
      'metodo': 'efectivo',
      'monto': 4000,
    };
    expect(await ldb.upsertMirror('pagos', 7, data, 10), isTrue);
    // Desfase sembrado: la columna dice otra fecha que el JSON.
    await db.update('pagos', {'fecha': '1999-01-01'},
        where: 'id=?', whereArgs: [7]);
    final antes = LocalDb.derivadasRecalculadasSinCambio;
    // Mismo dato: camino «sin cambio» (devuelve false)…
    expect(await ldb.upsertMirror('pagos', 7, data, 10), isFalse);
    // …pero la derivada queda reparada y contada.
    final filas = await db.query('pagos', where: 'id=?', whereArgs: [7]);
    expect(filas.single['fecha'], '2026-12-01');
    expect(LocalDb.derivadasRecalculadasSinCambio, antes + 1);
  });

  test('fila al día: el re-upsert idéntico no cuenta reparaciones',
      () async {
    await _abrirDbVacia();
    final ldb = LocalDb.instance;
    final data = <String, dynamic>{
      'fecha': '2026-12-02',
      'cliente_id': 43,
      'metodo': 'transferencia',
      'monto': 5000,
    };
    expect(await ldb.upsertMirror('pagos', 8, data, 3), isTrue);
    final antes = LocalDb.derivadasRecalculadasSinCambio;
    expect(await ldb.upsertMirror('pagos', 8, data, 3), isFalse);
    expect(LocalDb.derivadasRecalculadasSinCambio, antes);
  });
}
