/// 1.49 (A7c-01): mirrorPorPrefijoFecha devuelve lo
/// mismo que el escaneo allMirror + prefijo de 10
/// caracteres que Mi Día hacía en memoria sobre
/// turnos_cierre.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  test('el lector por prefijo iguala al escaneo con prefijo', () async {
    await _abrirDbVacia();
    final db = LocalDb.instance;
    await db.upsertMirror('turnos_cierre', 1,
        {'fecha': '2026-12-11', 'turno': 'mañana'}, 201);
    await db.upsertMirror('turnos_cierre', 2,
        {'fecha': '2026-12-11T22:30:00', 'turno': 'noche'}, 202);
    await db.upsertMirror('turnos_cierre', 3,
        {'fecha': '2026-12-10', 'turno': 'tarde'}, 203);
    await db.upsertMirror(
        'turnos_cierre', 4, {'turno': 'tarde'}, 204);

    final escaneo = (await db.allMirror('turnos_cierre')).where((m) {
      final f = '${m['fecha'] ?? ''}';
      return f.length >= 10 && f.substring(0, 10) == '2026-12-11';
    }).toList();
    final lector = await db.mirrorPorPrefijoFecha(
        'turnos_cierre', 'fecha', '2026-12-11');
    expect(escaneo.length, 2);
    expect(lector.map((m) => m['id']).toSet(),
        escaneo.map((m) => m['id']).toSet());
  });
}
