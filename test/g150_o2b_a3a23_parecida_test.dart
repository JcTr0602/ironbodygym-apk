/// 1.50 (A3a-23): en `buscarOpRecienteParecida`, una op con
/// `creada_ts` ilegible se saltaba ANTES del try sin marcar
/// huboIlegible: el triestado devolvía «sin parecida» cuando
/// lo honesto es «no verificable» (fail-closed P-GES-05).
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
  test('creada_ts ilegible -> noVerificable; sin ops -> '
      'sinParecida', () async {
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

    final sinOps = await buscarOpRecienteParecida(
        tipo: 'venta_suplemento', coincide: (_) => true);
    expect(sinOps.estado, EstadoParecida.sinParecida);

    await db.insert('ops_queue', {
      'op_uuid': 'uuid-ilegible',
      'tipo': 'venta_suplemento',
      'payload': jsonEncode({'cliente_id': 7}),
      'estado': 'pendiente',
      'creada_ts': 'no-es-una-fecha',
      'telegram_id': 777,
    });
    final r = await buscarOpRecienteParecida(
        tipo: 'venta_suplemento', coincide: (_) => true);
    expect(r.estado, EstadoParecida.noVerificable);
    expect(r.motivoNoVerificable, 'payload_ilegible');
    await db.close();
  });
}
