// 1.50 · A2-22·B (ADJ-150-07) — si la recolección de
// incidencias privadas FALLA, la purga NO borra privadas:
// fail-closed. (M4B-05 ya cubría el fallo de la lectura de
// protegidas; quedaba el de la recolección misma, que dejaba
// el conjunto vacío y el WHERE sin exclusiones.)
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('recolección rota (tabla local ausente): la privada del '
      'espejo sobrevive y la purga completa', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = 'test_g150_a222b.db';
    await LocalDb.resetParaTest();
    final dir = await getDatabasesPath();
    for (final suf in ['', '-wal', '-shm']) {
      try {
        await File(p.join(dir, 'test_g150_a222b.db$suf')).delete();
      } catch (_) {}
    }
    final db = LocalDb.instance;
    final d = await db.db;
    await d.insert('incidencias_mirror', {
      'id': 'inc-a222b',
      'tipo': 'sync',
      'descripcion': 'Nota privada',
      'estado': 'pendiente',
      'creada_por': 'Jc',
      'creada_en': '2026-11-01T10:00:00-04:00',
      'actualizada_en': '2026-11-01T10:00:00-04:00',
      'visibilidad': 'privada',
      'sync_seq': 50,
    });
    // La recolección de privadas lee incidencias_local: sin
    // la tabla, esa lectura lanza (como un fallo de E/S).
    await d.execute(
        'ALTER TABLE incidencias_local RENAME TO incidencias_local_away');
    // La purga completa sin lanzar…
    await db.purgarDatosSensibles();
    // …y la privada del espejo NO se borró a ciegas.
    final espejo = await d.query('incidencias_mirror',
        where: 'id = ?', whereArgs: ['inc-a222b']);
    expect(espejo, hasLength(1),
        reason: 'sin saber qué es privado/protegido, no se purga '
            'ninguna privada');
    LocalDb.nombreArchivoDbForzado = null;
  });
}
