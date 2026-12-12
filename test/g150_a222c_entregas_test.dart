// 1.50 · A2-22·C (ADJ-150-07) — el fallo real al leer el
// espejo de entregas se propaga; solo la tabla ausente
// equivale a espejo vacío. El dinero no se calcula en
// silencio con medio espejo.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque2_resto.dart';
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
  test('tabla espejo ausente: lista vacía, sin lanzar', () async {
    final db = await _abrirDbVacia();
    await db.execute(
        'ALTER TABLE espejo_entregas_efectivo RENAME TO espejo_away');
    expect(await entrenadoresConEntregasC1(), isEmpty);
  });

  test('fallo real (columna ausente en la vía filtrada): '
      'se propaga', () async {
    final db = await _abrirDbVacia();
    await db.execute(
        'ALTER TABLE espejo_entregas_efectivo RENAME TO espejo_base');
    // Vista rota: la consulta al espejo lanza «no such column»
    // (fallo real, no tabla ausente): debe propagarse por
    // allMirrorEntregas y por el llamador, no convertirse en
    // espejo vacío silencioso.
    await db.execute('CREATE VIEW espejo_entregas_efectivo AS '
        'SELECT columna_que_no_existe FROM espejo_base');
    await expectLater(
      entrenadoresConEntregasC1(),
      throwsA(isA<DatabaseException>()),
    );
  });
}
