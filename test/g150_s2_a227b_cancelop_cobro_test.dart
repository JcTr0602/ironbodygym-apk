// 1.50 (A2-27·B): el deshacer de un cobro va por cancelOp
// — la reversión del vencimiento optimista nace atómica
// en la misma transacción que el borrado de la op (la
// foto/restauración manual quedan como respaldo).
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
  test('cancelOp de un pago_mensual pendiente revierte el '
      'vencimiento optimista y borra la op en un solo acto',
      () async {
    final db = await _abrirDbVacia();
    final ldb = LocalDb.instance;
    // Espejo con el vencimiento optimista pintado por la op.
    await ldb.upsertMirror('clientes', 9, {
      'nombre': 'Prueba',
      'pagado_hasta': '2026-12-20',
      'ultimo_pago_op_uuid': 'cobro-1',
    }, 5);
    await ldb.queueOp(
      opUuid: 'cobro-1',
      tipo: 'pago_mensual',
      payload: {
        'cliente_id': 9,
        'pagado_hasta': '2026-12-20',
        'pagado_hasta_anterior': '2026-11-20',
      },
    );

    expect(await ldb.cancelOp('cobro-1'), isTrue);

    final ops = await ldb.opsDeTipo('pago_mensual',
        estados: const ['pendiente', 'error']);
    expect(ops.where((o) => o['op_uuid'] == 'cobro-1'), isEmpty);
    final filas = await db.query('clientes',
        where: 'id=?', whereArgs: [9]);
    final data =
        jsonDecode(filas.single['data'] as String) as Map<String, dynamic>;
    expect(data['pagado_hasta'], '2026-11-20',
        reason: 'la reversión viajó con el borrado (atómica)');
    expect(data['ultimo_pago_op_uuid'], isNull,
        reason: 'el sello de la op muerta no sobrevive');
  });
}
