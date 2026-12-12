// 1.50 · A2-23·B — conteoSinSubirQuePurgaria comparte el
// predicado de la purga: las privadas PROTEGIDAS (trabajo
// vivo) no cuentan como «se perderán»; las purgables cuentan
// solo por lo que la purga borra y no está en el servidor.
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
  LocalDb.nombreArchivoDbForzado = 'test_g150_a223b.db';
  await LocalDb.resetParaTest();
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_g150_a223b.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  return LocalDb.instance.db;
}

Future<void> _incidencia(Database d, String id,
    {String syncEstado = 'synced'}) async {
  await d.insert('incidencias_local', {
    'id': id,
    'tipo': 'sync',
    'descripcion': 'Nota $id',
    'estado': 'pendiente',
    'creada_por': 'Jc',
    'creada_en': '2026-11-01T10:00:00-04:00',
    'visibilidad': 'privada',
    'sync_estado': syncEstado,
  });
}

Future<void> _op(Database d, String uuid, String tipo, String estado,
    Map<String, dynamic> payload) async {
  await d.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': tipo,
    'payload': jsonEncode(payload),
    'estado': estado,
    'creada_ts': '2026-12-01T10:00:00.000',
  });
}

void main() {
  test('protegida con op viva: NO cuenta; purgable con op '
      'rechazada y foto sin confirmar: cuenta 2', () async {
    final d = await _abrirDbVacia();
    final ldb = LocalDb.instance;
    // Protegida: privada con una op VIVA (pendiente).
    await _incidencia(d, 'inc-protegida');
    await _op(d, 'op-viva', 'crear_incidencia', 'pendiente',
        {'id': 'inc-protegida', 'visibilidad': 'privada'});
    // Purgable: privada sincronizada, sin trabajo vivo; su
    // crear quedó RECHAZADA (nunca subió) y tiene una foto
    // sin confirmar: ambas se pierden en la purga.
    await _incidencia(d, 'inc-purgable');
    await _op(d, 'op-rechazada', 'crear_incidencia', 'rechazada',
        {'id': 'inc-purgable', 'visibilidad': 'privada'});
    await d.insert('incidencias_fotos', {
      'id': 'foto-1',
      'incidencia_id': 'inc-purgable',
      'local_path': '/tmp/foto-1.jpg',
      'creado_en': '2026-11-01T10:00:00-04:00',
      'sync_estado': 'pending',
    });
    final c = await ldb.conteoSinSubirQuePurgaria();
    expect(c.indeterminado, isFalse);
    expect(c.incidencias, 2,
        reason: 'solo la op rechazada y la foto de la purgable; '
            'la protegida y su op viva quedan en el teléfono');
    LocalDb.nombreArchivoDbForzado = null;
  });
}
