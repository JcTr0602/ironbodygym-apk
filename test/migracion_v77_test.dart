/// Prueba de actualización sin pérdida (Gestión 1.38,
/// ARGON-USD-APP): migración v76 → v77 — nace la gemela
/// local del espejo de entregas USD.
///
/// El servidor partió la publicación del espejo por
/// moneda (IBG-USD-SRV #2): `sync_entregas_efectivo` es
/// siempre CUP y las filas USD viven en
/// `sync_entregas_efectivo_usd`. La app baja la gemela a
/// su propia tabla local, con su propio watermark.
///
/// 1. Instalación limpia: la BD nace en v77 con la
///    gemela (forma genérica de espejo) y su watermark
///    sembrado en 0.
/// 2. Upgrade 76→77: la gemela nace, el watermark nace
///    en 0 y el espejo CUP (con una fila viva) no se
///    toca.
/// 3. Paridad: PRAGMA de la gemela en la limpia == en
///    la migrada.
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
  LocalDb.nombreArchivoDbForzado = 'test_migracion_v77_test.db';
  try {
    // ignore: deprecated_member_use
    await Supabase.initialize(
        url: 'http://127.0.0.1:9', publishableKey: 'dummy');
  } catch (_) {}
  await LocalDb.resetParaTest();
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_migracion_v77_test.db$suf'))
          .delete();
    } catch (_) {}
  }
}

Future<Map<String, String>> _infoGemela(Database db) async {
  final cols = await db
      .rawQuery('PRAGMA table_info(espejo_entregas_efectivo_usd)');
  return {
    for (final c in cols)
      '${c['name']}':
          '${c['type']}|nn=${c['notnull']}|dflt=${c['dflt_value']}|pk=${c['pk']}',
  };
}

/// Simula una instalación en v76 (la 1.38 sin esta
/// corrección): la gemela no existe, su watermark
/// tampoco, y el espejo CUP guarda una fila viva.
Future<void> _degradarAV76(Database db) async {
  await db.execute('DROP TABLE espejo_entregas_efectivo_usd');
  await db.delete('meta',
      where: 'k = ?',
      whereArgs: ['wm_espejo_entregas_efectivo_usd']);
  await LocalDb.instance.upsertMirror('espejo_entregas_efectivo', 7001, {
    'op_uuid': 'uuid-cup-viva',
    'entrenador_telegram_id': 111,
    'monto_entregado': 5000,
    'fecha_habana': '2026-11-19',
    'autor_dueno_id': 735772141,
    'movimiento': 'entrega_efectivo_dueno',
    'creada_ts': '2026-11-19T10:00:00-05:00',
    'op_ids_json': null,
    'resto_sin_ids': 5000,
    'moneda': 'CUP',
  }, 7001);
  await db.setVersion(76);
}

/// Reabre la BD tras degradar: dispara el onUpgrade real.
Future<Database> _reabrirTrasDegradar() async {
  var db = await LocalDb.instance.db;
  await _degradarAV76(db);
  await db.close();
  await LocalDb.resetParaTest(borrarArchivo: false);
  return LocalDb.instance.db;
}

void main() {
  test('limpia: la BD nace en v77 con la gemela USD y su '
      'watermark en 0', () async {
    await _init();
    final db = await LocalDb.instance.db;
    // 1.39 (v78): la versión actual subió tras esta pieza;
    // lo que este test garantiza es la gemela, no el número.
    expect(await db.getVersion(), LocalDb.versionActual);
    final info = await _infoGemela(db);
    expect(info.keys, ['id', 'data', 'sync_seq'],
        reason: 'la gemela lleva la forma genérica de '
            'espejo, como la del CUP');
    expect(info['id'], contains('pk=1'));
    expect(
        await LocalDb.instance
            .getMeta('wm_espejo_entregas_efectivo_usd'),
        '0',
        reason: 'su cursor nace en 0: watermark propio, '
            'jamás heredado del global ni del espejo CUP');
  });

  test('upgrade 76→77: la gemela nace y el espejo CUP '
      'queda intacto', () async {
    await _init();
    final db = await _reabrirTrasDegradar();
    // La cadena sigue hasta la versión actual (v78 en 1.39).
    expect(await db.getVersion(), LocalDb.versionActual);
    expect((await _infoGemela(db)).keys, ['id', 'data', 'sync_seq']);
    expect(
        await LocalDb.instance
            .getMeta('wm_espejo_entregas_efectivo_usd'),
        '0');
    final cup =
        await LocalDb.instance.allMirror('espejo_entregas_efectivo');
    expect(cup, hasLength(1),
        reason: 'la migración no toca el espejo CUP');
    expect(cup.single['op_uuid'], 'uuid-cup-viva');
    expect(
        await LocalDb.instance
            .allMirror('espejo_entregas_efectivo_usd'),
        isEmpty,
        reason: 'la gemela nace vacía: las filas USD '
            'llegan por su primer pull');
  });

  test('paridad: table_info de la gemela onCreate == '
      'onUpgrade 76→77', () async {
    await _init();
    var db = await LocalDb.instance.db;
    final limpia = await _infoGemela(db);
    await db.close();
    await LocalDb.resetParaTest(borrarArchivo: false);
    db = await _reabrirTrasDegradar();
    expect(await _infoGemela(db), limpia);
  });
}
