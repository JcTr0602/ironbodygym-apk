// 1.50 (A2-25·B): la barrera de importación es fail-closed
// — iniciarMantenimientoEstricto dice si la marca quedó
// puesta (la importación aborta si no); el lector general
// sigue fail-open.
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
  test('estricto: pone la barrera, mantenimientoActivo la ve y '
      'finMantenimiento la retira', () async {
    await _abrirDbVacia();
    final ldb = LocalDb.instance;
    await ldb.finMantenimiento();
    expect(await ldb.iniciarMantenimientoEstricto(), isTrue);
    expect(await ldb.mantenimientoActivo(), isTrue);
    await ldb.finMantenimiento();
    expect(await ldb.mantenimientoActivo(), isFalse);
  });
}
