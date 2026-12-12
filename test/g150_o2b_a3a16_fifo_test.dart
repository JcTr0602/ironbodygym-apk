/// 1.50 (A3a-16): el bucle de ventas de `filasPendientesCupFifo`
/// exigía solo `esPendiente(entregado)`: una venta por
/// transferencia o anulada entraba como cobrable FIFO. Con las
/// guardas de los lectores hermanos, solo la venta en efectivo
/// viva y pendiente se ofrece a cobro.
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
  var seq = 3100;
  Future<Database> abrirDbVacia() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    return await LocalDb.instance.db;
  }

  Future<void> espejo(Database db, String tabla, int id,
      Map<String, dynamic> data,
      {Map<String, Object?>? cols}) async {
    await db.insert(tabla, {
      'id': id,
      'data': jsonEncode(data),
      'sync_seq': seq++,
      if (cols != null) ...cols,
    });
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  test('FIFO: transferencia y anulada NO se ofrecen; la '
      'efectivo pendiente sí', () async {
    final db = await abrirDbVacia();
    const tid = 777;
    Map<String, dynamic> venta(int id, Map<String, dynamic> extra) => {
          'id': id,
          'registrado_por': tid,
          'total': 500,
          'moneda': 'CUP',
          'entregado': 0,
          'fecha': '2026-11-05',
          ...extra,
        };
    await espejo(db, 'ventas_suplementos', 31, venta(31, {}),
        cols: {'moneda': 'CUP'});
    await espejo(
        db,
        'ventas_suplementos',
        32,
        venta(32, {'metodo': 'transferencia'}),
        cols: {'moneda': 'CUP'});
    await espejo(db, 'ventas_suplementos', 33, venta(33, {'anulada': 1}),
        cols: {'moneda': 'CUP'});

    final filas = await filasPendientesCupFifo(tid);
    expect(filas.map((f) => f.id), [31]);
    expect(filas.single.tabla, 'ventas_suplementos');
    expect(filas.single.monto, 500);
    await db.close();
  });
}
