// 1.50 · A2-30·B (ADJ-150-07) — los fallbacks sin JSON1 de
// mirrorFiltrado y mirrorPorCampo usan el MISMO predicado
// que su rama principal (ids normalizados; comparación
// tipada, no por texto). Una fila corrupta fuerza el
// fallback (json_extract aborta la consulta entera).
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
  test('mirrorPorCampo: el fallback tipado no empareja el '
      'texto "5" con el num 5', () async {
    final db = await _abrirDbVacia();
    await db.insert('suplementos', {
      'id': 1,
      'data': jsonEncode({'id': 1, 'pomo_id': 5}),
      'sync_seq': 1,
    });
    await db.insert('suplementos', {
      'id': 2,
      'data': jsonEncode({'id': 2, 'pomo_id': '5'}),
      'sync_seq': 2,
    });
    // Fila corrupta: fuerza el fallback Dart.
    await db.insert('suplementos', {
      'id': 3,
      'data': 'esto-no-es-json{',
      'sync_seq': 3,
    });
    final r = await LocalDb.instance
        .mirrorPorCampo('suplementos', 'pomo_id', 5);
    expect(r.map((m) => m['id']), [1],
        reason: 'como json_extract: el num 5 solo empareja el num');
  });

  test('mirrorFiltrado: el fallback normaliza los ids como '
      'la rama principal', () async {
    final db = await _abrirDbVacia();
    await db.insert('pagos', {
      'id': 1,
      'data': jsonEncode({'id': 1, 'telegram_user_id': 123}),
      'sync_seq': 1,
    });
    await db.insert('pagos', {
      'id': 2,
      'data': 'esto-no-es-json{',
      'sync_seq': 2,
    });
    // Filtro con el id como TEXTO contra el JSON numérico.
    final r = await LocalDb.instance
        .mirrorFiltrado('pagos', {'telegram_user_id': '123'});
    expect(r.map((m) => m['id']), [1]);
  });
}
