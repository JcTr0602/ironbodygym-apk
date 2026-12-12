// 1.50 · A2-24·B — estadosOps trocea el IN a 400: más uuids
// que el límite de variables de SQLite devuelven el mapa
// completo en vez de lanzar.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('estadosOps con 1000 uuids (> límite de variables)',
      () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    final d = await LocalDb.instance.db;
    final batch = d.batch();
    for (var i = 0; i < 1000; i++) {
      batch.insert('ops_queue', {
        'op_uuid': 'uuid-$i',
        'tipo': 'ajuste',
        'payload': '{}',
        'estado': i.isEven ? 'pendiente' : 'aplicada',
        'creada_ts': '2026-12-01T10:00:00.000',
      });
    }
    await batch.commit(noResult: true);
    final uuids = [for (var i = 0; i < 1000; i++) 'uuid-$i'];
    final estados = await LocalDb.instance.estadosOps(uuids);
    expect(estados.length, 1000);
    expect(estados['uuid-0'], 'pendiente');
    expect(estados['uuid-999'], 'aplicada');
  });
}
