/// 1.50 (A3a-24): `deshacerLiquidacion` guardaba la foto
/// ANTES de validar e ignoraba el false de
/// guardarFotoOpDeshecha: la foto de una op ya enviada
/// quedaba viva y `restaurarUltimaOpDeshecha` la reencolaba
/// como 'pendiente' (duplicado). Ahora: sin foto no se
/// deshace, si el borrado no procede la foto se invalida, y
/// restaurar rehúsa estados que no sean pendiente/error.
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

  Future<void> sembrarOp(Database db, String uuid, String estado) =>
      db.insert('ops_queue', {
        'op_uuid': uuid,
        'tipo': 'liquidar_caja',
        'payload': jsonEncode({
          'entrenador_telegram_id': 777,
          'entrenador_nombre': 'Entrenador',
          'monto_entregado': 100,
          'moneda': 'CUP',
        }),
        'estado': estado,
        'creada_ts': '2026-11-05T10:00:00',
        'telegram_id': 777,
      });

  test('op ya aplicada: deshacer=false, la foto NO queda viva '
      'y restaurar no resucita nada', () async {
    final db = await abrirDbVacia();
    await sembrarOp(db, 'uuid-aplicada', 'aplicada');
    expect(await deshacerLiquidacion('uuid-aplicada'), isFalse);
    final meta = await LocalDb.instance.getMeta(kMetaUltimaOpDeshecha);
    expect(meta == null || meta.isEmpty, isTrue,
        reason: 'la foto de la op aplicada debió invalidarse');
    final r = await restaurarUltimaOpDeshecha();
    expect(r.ok, isFalse);
    final filas = await db.query('ops_queue',
        where: 'op_uuid = ?', whereArgs: ['uuid-aplicada']);
    expect(filas.single['estado'], 'aplicada');
    await db.close();
  });

  test('op pendiente: deshacer=true y restaurar la devuelve',
      () async {
    final db = await abrirDbVacia();
    await sembrarOp(db, 'uuid-pendiente', 'pendiente');
    expect(await deshacerLiquidacion('uuid-pendiente'), isTrue);
    expect(
        await db.query('ops_queue',
            where: 'op_uuid = ?', whereArgs: ['uuid-pendiente']),
        isEmpty);
    final r = await restaurarUltimaOpDeshecha();
    expect(r.ok, isTrue);
    final filas = await db.query('ops_queue',
        where: 'op_uuid = ?', whereArgs: ['uuid-pendiente']);
    expect(filas.single['estado'], 'pendiente');
    await db.close();
  });

  test('foto envenenada (estado enviada): restaurar rehúsa '
      'y no inserta', () async {
    final db = await abrirDbVacia();
    await LocalDb.instance.setMeta(
        kMetaUltimaOpDeshecha,
        jsonEncode({
          'fila': {
            'op_uuid': 'uuid-enviada',
            'tipo': 'liquidar_caja',
            'payload': '{}',
            'estado': 'enviada',
            'intentos': 1,
            'creada_ts': '2026-11-05T10:00:00',
            'telegram_id': 777,
          },
          'objetivo': 'la liquidación',
          'hora': '2026-11-05T10:00:00',
        }));
    final r = await restaurarUltimaOpDeshecha();
    expect(r.ok, isFalse);
    expect(await db.query('ops_queue'), isEmpty);
    await db.close();
  });
}
