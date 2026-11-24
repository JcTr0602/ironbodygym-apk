/// Argón M4B-05 (1.39): purgarDatosSensibles fallaba en
/// dirección DESTRUCTIVA. El cálculo de idsProtegidas
/// (conservación F-23) iba envuelto en un catch mudo: si
/// la lectura fallaba (disco lleno, E/S, corrupción), el
/// conjunto quedaba vacío y la purga al cerrar sesión
/// destruía TODAS las incidencias privadas, incluidas
/// las aún no sincronizadas y sus ops vivas. Además el
/// DELETE de ops hijas (cambiar_estado / comentario /
/// foto) no filtraba por estado terminal, a diferencia
/// de su hermano de crear/editar (H-CB-3).
///
/// Cazadores:
///  A) Con la lectura de protegidas rota (columna
///     sync_estado ausente), la purga NO destruye la
///     privada sin sincronizar ni su op viva, y completa
///     sin lanzar.
///  B) Camino feliz intacto: la privada sincronizada y
///     sin trabajo vivo SÍ se purga, con su op hija
///     terminal; la protegida por F-23 sobrevive.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _init() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  LocalDb.nombreArchivoDbForzado = 'test_argon_m4b_05.db';
  await LocalDb.resetParaTest();
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_argon_m4b_05.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.instance.db;
}

Map<String, Object?> _inc(String id, {String syncEstado = 'synced'}) => {
      'id': id,
      'tipo': 'sync',
      'descripcion': 'Nota privada $id',
      'estado': 'pendiente',
      'creada_por': 'Jc',
      'creada_en': '2026-11-01T10:00:00-04:00',
      'visibilidad': 'privada',
      'sync_estado': syncEstado,
    };

Map<String, Object?> _incMirror(String id, int seq) => {
      'id': id,
      'tipo': 'sync',
      'descripcion': 'Nota privada $id',
      'estado': 'pendiente',
      'creada_por': 'Jc',
      'creada_en': '2026-11-01T10:00:00-04:00',
      'actualizada_en': '2026-11-01T10:00:00-04:00',
      'visibilidad': 'privada',
      'sync_seq': seq,
    };

void main() {
  test(
      'M4B-05 A: lectura de protegidas rota → la purga '
      'protege todas las privadas y no destruye la op viva',
      () async {
    await _init();
    final db = LocalDb.instance;
    final d = await db.db;

    // Privada SIN sincronizar (trabajo local real) + su
    // espejo, y una op hija viva que la referencia.
    await d.insert(
        'incidencias_local', _inc('inc-m4b05-a', syncEstado: 'pending'));
    await d.insert('incidencias_mirror', _incMirror('inc-m4b05-a', 50));
    await db.queueOp(
        opUuid: 'op-m4b05-a',
        tipo: 'cambiar_estado_incidencia',
        payload: {'id': 'inc-m4b05-a', 'estado': 'en_proceso'});

    // Fallo de lectura inyectado: la consulta de
    // protegidas pide sync_estado de incidencias_local;
    // sin la columna, esa lectura lanza DatabaseException
    // (el mismo efecto que un SQLITE_FULL/IO en campo).
    await d.execute('ALTER TABLE incidencias_local '
        'RENAME COLUMN sync_estado TO sync_estado_roto');

    // La purga debe completar sin lanzar…
    await db.purgarDatosSensibles();

    // …y NO haber destruido ni la fila espejo ni la op.
    final espejo = await d.query('incidencias_mirror',
        where: 'id = ?', whereArgs: ['inc-m4b05-a']);
    expect(espejo, hasLength(1),
        reason: 'la privada sin sincronizar sobrevivió a la purga');
    final ops = await d.query('ops_queue',
        where: 'op_uuid = ?', whereArgs: ['op-m4b05-a']);
    expect(ops, hasLength(1),
        reason: 'la op viva de la protegida no se destruyó');
  });

  test(
      'M4B-05 B: camino feliz — la privada sincronizada '
      'se purga con su op hija terminal; la protegida '
      'por op viva sobrevive', () async {
    await _init();
    final db = LocalDb.instance;
    final d = await db.db;

    // Purgable: sincronizada, sin ops vivas.
    await d.insert('incidencias_local', _inc('inc-m4b05-b'));
    await d.insert('incidencias_mirror', _incMirror('inc-m4b05-b', 60));
    // Su op hija TERMINAL sí debe irse con ella.
    await db.queueOp(
        opUuid: 'op-m4b05-b-term',
        tipo: 'cambiar_estado_incidencia',
        payload: {'id': 'inc-m4b05-b', 'estado': 'resuelta'});
    await d.update('ops_queue', {'estado': 'aplicada'},
        where: 'op_uuid = ?', whereArgs: ['op-m4b05-b-term']);

    // Protegida F-23: sincronizada pero con op viva.
    await d.insert('incidencias_local', _inc('inc-m4b05-c'));
    await d.insert('incidencias_mirror', _incMirror('inc-m4b05-c', 61));
    await db.queueOp(
        opUuid: 'op-m4b05-c-viva',
        tipo: 'agregar_comentario_incidencia',
        payload: {'incidencia_id': 'inc-m4b05-c', 'texto': 'ojo'});

    await db.purgarDatosSensibles();

    final purgada = await d.query('incidencias_mirror',
        where: 'id = ?', whereArgs: ['inc-m4b05-b']);
    expect(purgada, isEmpty,
        reason: 'la privada sincronizada sí se purga');
    final opTerm = await d.query('ops_queue',
        where: 'op_uuid = ?', whereArgs: ['op-m4b05-b-term']);
    expect(opTerm, isEmpty,
        reason: 'la op hija terminal se purga con su incidencia');
    final protegida = await d.query('incidencias_mirror',
        where: 'id = ?', whereArgs: ['inc-m4b05-c']);
    expect(protegida, hasLength(1),
        reason: 'la protegida por op viva sobrevive');
    final opViva = await d.query('ops_queue',
        where: 'op_uuid = ?', whereArgs: ['op-m4b05-c-viva']);
    expect(opViva, hasLength(1));
  });
}
