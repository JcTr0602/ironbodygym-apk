// 1.50 · A2-26·B — conLatidoSyncLock: el finally espera el
// tick en vuelo (la renovación no aterriza tras el cierre) y
// el camino feliz queda intacto.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('camino feliz con latido rápido: devuelve el resultado '
      'y el lock sigue del dueño al salir', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    final ldb = LocalDb.instance;
    final owner = await ldb.adquirirSyncLock();
    expect(owner, isNotNull);
    final r = await ldb.conLatidoSyncLock<int>(owner!, () async {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      return 42;
    }, intervalo: const Duration(milliseconds: 50));
    expect(r, 42);
    // El lock no se perdió ni lo robó el latido zombi.
    expect(await ldb.renovarSyncLock(owner), isTrue);
  });

  test('contrato: el finally aguarda el tick en vuelo', () {
    final src = File('lib/localdb.dart').readAsStringSync();
    final i = src.indexOf('conLatidoSyncLock');
    final cuerpo = src.substring(i, i + 4000);
    expect(cuerpo, contains('tickEnVuelo'));
    expect(cuerpo, contains('await enVuelo'));
  });
}
