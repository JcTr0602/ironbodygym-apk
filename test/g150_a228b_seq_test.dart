// 1.50 · A2-28·B (ADJ-150-06) — seqFilaMirror convierte el
// sync_seq por tipo: un String numérico da ok:true con su
// seq, no un TypeError disfrazado de ok:false.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('sync_seq como TEXT en la fila: ok:true y seq leído',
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
    // Tabla espejo artesanal con sync_seq de afinidad TEXT.
    await d.execute('CREATE TABLE espejo_seq_rara '
        '(id INTEGER PRIMARY KEY, data TEXT, sync_seq TEXT)');
    await d.insert('espejo_seq_rara', {
      'id': 3,
      'data': jsonEncode({'id': 3}),
      'sync_seq': '4321',
    });
    final r = await LocalDb.instance.seqFilaMirror('espejo_seq_rara', '3');
    expect(r.ok, isTrue);
    expect(r.seq, 4321);
  });
}
