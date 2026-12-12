/// 1.50 (A3a-17): `pendienteEntregaUsd` sumaba `_montoUsdOp`
/// de la op `saldar_fiado_suplemento` sin la guarda D-02 que
/// la gemela CUP sí aplica: un fiado USD ya saldado en el
/// espejo (y ya sumado por el bucle de espejo) se contaba
/// dos veces hasta el pull.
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
  var seq = 4100;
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

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  test('fiado USD ya saldado en espejo: la op de saldo NO '
      'duplica el pendiente USD', () async {
    final db = await abrirDbVacia();
    const tid = 777;
    // Venta USD ya saldada en el espejo (es_fiado=0 tras
    // marcarFiadoSaldado), pendiente de entregar: el bucle
    // de espejo la suma UNA vez (10).
    await db.insert('ventas_suplementos', {
      'id': 41,
      'data': jsonEncode({
        'id': 41,
        'registrado_por': tid,
        'total': 10,
        'moneda': 'USD',
        'entregado': 0,
        'es_fiado': 0,
        'fecha': '2026-11-05',
        'op_uuid': 'uuid-venta-41',
      }),
      'sync_seq': seq++,
      'moneda': 'USD',
    });
    // La op de saldo sigue en cola (otro op_uuid: el cruce
    // B-03 no la descarta). Sin la guarda sumaría otros 10.
    await db.insert('ops_queue', {
      'op_uuid': 'uuid-saldo-41',
      'tipo': 'saldar_fiado_suplemento',
      'payload': jsonEncode({
        'venta_id': 41,
        'moneda': 'USD',
        'metodo': 'efectivo',
        'monto': 10,
      }),
      'estado': 'pendiente',
      'creada_ts': '2026-11-05T10:00:00',
      'telegram_id': tid,
    });

    expect(await pendienteEntregaUsd(tid), 10);
    await db.close();
  });
}
