/// Prueba de actualización sin pérdida de datos (Gestión
/// 1.38, recogida USD): migración v75 → v76.
///
/// - El libro local `entregas_efectivo` gana la columna
///   `moneda TEXT NOT NULL DEFAULT 'CUP'`: toda fila
///   anterior a la pieza es CUP por definición (el libro
///   no conocía otra moneda) y así debe quedar.
///
/// 1. Instalación limpia: la BD nace en v76 con la
///    columna y su DEFAULT (paridad onCreate).
/// 2. Upgrade 75→76 con una fila viva del libro: la fila
///    sobrevive intacta y su moneda queda 'CUP'.
/// 3. Paridad de esquema: PRAGMA de `entregas_efectivo`
///    en la limpia == en la migrada.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _init() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  LocalDb.nombreArchivoDbForzado = 'test_migracion_v76_test.db';
  try {
    // ignore: deprecated_member_use
    await Supabase.initialize(
        url: 'http://127.0.0.1:9', publishableKey: 'dummy');
  } catch (_) {}
  await LocalDb.resetParaTest();
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_migracion_v76_test.db$suf'))
          .delete();
    } catch (_) {}
  }
}

Future<Map<String, String>> _infoEntregas(Database db) async {
  final cols =
      await db.rawQuery('PRAGMA table_info(entregas_efectivo)');
  return {
    for (final c in cols)
      '${c['name']}':
          '${c['type']}|nn=${c['notnull']}|dflt=${c['dflt_value']}|pk=${c['pk']}',
  };
}

/// Simula una instalación en v75: parte de la BD real,
/// le quita SOLO la columna de v76 y deja una fila viva
/// del libro, en la forma que la 1.37.1 la escribía.
Future<void> _degradarAV75(Database db) async {
  await db.execute(
      'ALTER TABLE entregas_efectivo DROP COLUMN moneda');
  await db.insert('entregas_efectivo', {
    'op_uuid': 'uuid-v75-viva',
    'entrenador_telegram_id': 111,
    'monto_entregado': 5000,
    'fecha_habana': '2026-11-19',
    'autor_dueno_id': 735772141,
    'creada_ts': '2026-11-19T10:00:00-04:00',
    'op_ids_json': null,
    'resto_sin_ids': 5000,
  });
  await db.setVersion(75);
}

/// Reabre la BD tras degradar: dispara el onUpgrade real.
Future<Database> _reabrirTrasDegradar() async {
  var db = await LocalDb.instance.db;
  await _degradarAV75(db);
  await db.close();
  await LocalDb.resetParaTest(borrarArchivo: false);
  return LocalDb.instance.db;
}

void main() {
  test('limpia: la BD nace con la moneda del libro (v76)', () async {
    await _init();
    final db = await LocalDb.instance.db;
    // ARGON-USD-APP (espejo USD): la versión vigente ya
    // es la 77 (la gemela del espejo); la columna v76 se
    // sigue asertando aquí, que es su batería.
    expect(LocalDb.versionActual, 77);
    expect(await db.getVersion(), 77);
    final info = await _infoEntregas(db);
    expect(info['moneda'], "TEXT|nn=1|dflt='CUP'|pk=0",
        reason: 'sin la columna, ninguna recogida USD puede '
            'asentarse en el libro local con su moneda');
  });

  test('upgrade 75→76: la fila viva del libro sobrevive y queda CUP',
      () async {
    await _init();
    final db = await _reabrirTrasDegradar();
    // La cadena corre hasta la versión vigente (77 tras
    // el espejo USD); el delta que esta batería juzga es
    // el de la columna.
    expect(await db.getVersion(), 77);
    final filas = await db.query('entregas_efectivo',
        where: 'op_uuid = ?', whereArgs: ['uuid-v75-viva']);
    expect(filas, hasLength(1),
        reason: 'la migración no puede perder filas vivas');
    expect(filas.first['monto_entregado'], 5000);
    expect(filas.first['moneda'], 'CUP',
        reason: 'toda fila anterior a la pieza es CUP por '
            'definición: el DEFAULT la sella al migrar');
  });

  test('paridad: table_info de entregas_efectivo onCreate == '
      'onUpgrade 75→76', () async {
    await _init();
    var db = await LocalDb.instance.db;
    final limpia = await _infoEntregas(db);
    db = await _reabrirTrasDegradar();
    final migrada = await _infoEntregas(db);
    expect(migrada, limpia);
  });
}
