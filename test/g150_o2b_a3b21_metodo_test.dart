/// 1.50 (A3b-21): la rama COLA de `cobradoHoyPorMetodo`
/// forzaba 'efectivo' para toda op venta_suplemento pese a
/// que el payload trae metodo_pago desde P-GES-04, e
/// `historialTurno` sumaba la venta del espejo con método
/// 'efectivo' fijo sin mirar esVentaSuplementoTransferencia.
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
  test('venta por transferencia: cola y espejo clasifican '
      'transferencia, no efectivo', () async {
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

    // Op en cola (aún sin espejo): venta por transferencia.
    await db.insert('ops_queue', {
      'op_uuid': 'uuid-venta-tr',
      'tipo': 'venta_suplemento',
      'payload': jsonEncode({
        'precio': 500,
        'cantidad': 2,
        'metodo_pago': 'transferencia',
        'fecha': hoy,
        'moneda': 'CUP',
      }),
      'estado': 'pendiente',
      'creada_ts': '${hoy}T10:00:00-05:00',
      'telegram_id': tid,
    });
    final porMetodo = await cobradoHoyPorMetodo(soloTelegramId: tid);
    expect(porMetodo['transferencia'], 1000);
    expect(porMetodo['efectivo'], 0);

    // La misma venta ya espejada: historialTurno la clasifica
    // transferencia.
    await db.insert('ventas_suplementos', {
      'id': 95,
      'data': jsonEncode({
        'id': 95,
        'registrado_por': tid,
        'total': 800,
        'moneda': 'CUP',
        'metodo': 'transferencia',
        'entregado': 0,
        'fecha': hoy,
      }),
      'sync_seq': 9500,
      'moneda': 'CUP',
      'fecha': hoy,
    });
    final hist = await historialTurno(tid);
    final dia = hist.firstWhere((d) => d['fecha'] == hoy);
    expect(dia['transferencia'], 800);
    expect(dia['efectivo'], 0);
    await db.close();
  });
}
