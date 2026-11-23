/// Prueba de actualización sin pérdida (Gestión 1.39,
/// G-F-01): migración v77 → v78 — la columna indexada
/// `entregado_dia` del espejo pagos (patrón v26).
///
/// 1. Instalación limpia: la BD nace en v78 con la columna
///    y el índice idx_pagos_entregado_dia.
/// 2. Upgrade 77→78: la columna nace, se rellena desde el
///    JSON (un `entregado_ts` con zona Z cae en su día de
///    negocio Habana, no en el día crudo UTC) y el índice
///    existe; las filas sin marca quedan en NULL.
/// 3. Paridad: PRAGMA table_info(pagos) + índices de la
///    limpia == de la migrada (SQL normalizado).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _init() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  LocalDb.nombreArchivoDbForzado = 'test_migracion_v78_test.db';
  await LocalDb.resetParaTest();
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_migracion_v78_test.db$suf')).delete();
    } catch (_) {}
  }
}

Future<Map<String, String>> _infoPagos(Database db) async {
  final cols = await db.rawQuery('PRAGMA table_info(pagos)');
  return {
    for (final c in cols)
      '${c['name']}':
          '${c['type']}|nn=${c['notnull']}|dflt=${c['dflt_value']}|pk=${c['pk']}',
  };
}

Future<Set<String>> _indicesPagos(Database db) async {
  final rows = await db.rawQuery(
      "SELECT name, sql FROM sqlite_master WHERE type='index' "
      "AND tbl_name='pagos'");
  return {
    for (final r in rows)
      '${r['name']}:${('${r['sql'] ?? ''}').replaceAll(RegExp(r'\s+'), ' ').toUpperCase()}',
  };
}

Future<void> _pago(Database db,
    {required int id, String? entregadoTs}) async {
  await db.insert('pagos', {
    'id': id,
    'data': jsonEncode({
      'id': id,
      'cliente_id': 11,
      'fecha': '2026-11-20',
      'monto': 2000,
      'metodo': 'efectivo',
      if (entregadoTs != null) 'entregado_ts': entregadoTs,
    }),
    'sync_seq': 300 + id,
    'fecha': '2026-11-20',
    'cliente_id': 11,
    'metodo': 'efectivo',
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('limpia v78: columna e índice de entregado_dia', () async {
    await _init();
    final db = await LocalDb.instance.db;
    expect(await db.getVersion(), 78);
    expect(LocalDb.versionActual, 78);
    final info = await _infoPagos(db);
    expect(info.containsKey('entregado_dia'), isTrue);
    expect(info['entregado_dia'], startsWith('TEXT'));
    final idx = await _indicesPagos(db);
    expect(idx.any((e) => e.startsWith('idx_pagos_entregado_dia:')),
        isTrue);
  });

  test('upgrade 77→78: backfill desde el JSON y paridad', () async {
    await _init();
    var db = await LocalDb.instance.db;
    // Filas vivas en v78 (el extractor las puebla al escribir).
    await _pago(db, id: 1, entregadoTs: '2026-11-22T03:30:00Z');
    await _pago(db, id: 2, entregadoTs: '2026-11-22');
    await _pago(db, id: 3);
    final infoLimpia = await _infoPagos(db);
    final idxLimpia = await _indicesPagos(db);

    // Revertir a v77: fuera columna e índice, versión 77.
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'test_migracion_v78_test.db');
    await LocalDb.resetParaTest();
    final crudo = await databaseFactoryFfi.openDatabase(dbPath);
    await crudo.execute('DROP INDEX IF EXISTS idx_pagos_entregado_dia');
    await crudo.execute('ALTER TABLE pagos DROP COLUMN entregado_dia');
    await crudo.execute('PRAGMA user_version = 77');
    expect(await crudo.getVersion(), 77);
    await crudo.close();

    // Reabrir con la app: corre el onUpgrade 77→78 real.
    db = await LocalDb.instance.db;
    expect(await db.getVersion(), 78);
    final filas = await db.rawQuery(
        'SELECT id, entregado_dia FROM pagos ORDER BY id');
    final porId = {
      for (final f in filas) (f['id'] as num).toInt(): f['entregado_dia'],
    };
    // 03:30Z = 22:30 Habana del día anterior.
    expect(porId[1], '2026-11-21');
    expect(porId[2], '2026-11-22');
    expect(porId[3], isNull);
    // Paridad limpia vs migrada.
    expect(await _infoPagos(db), infoLimpia);
    expect(await _indicesPagos(db), idxLimpia);
  });
}
