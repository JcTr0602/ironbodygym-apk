// 1.50 · A2-21·B — la cadena de auditoría sigue el orden de
// inserción (rowid), no el texto de creada_en: con el reloj
// atrasado la cadena no se bifurca.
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
  test('el previo es la última fila insertada aunque su '
      'creada_en sea menor (reloj atrasado)', () async {
    final db = await _abrirDbVacia();
    final ldb = LocalDb.instance;
    // Fila físicamente primera con fecha texto MAYOR.
    await db.insert('auditoria_local', {
      'id': 'aud_vieja',
      'actor_id': '1',
      'actor_nombre': 'A',
      'accion': 'x',
      'objeto_tipo': 't',
      'objeto_id': '1',
      'dispositivo_id': 'd',
      'hash_previo': null,
      'hash_propio': 'hash-primera',
      'creada_en': '2026-12-02T10:00:00.000-05:00',
      'sincronizada': 0,
    });
    // Fila físicamente segunda con fecha texto MENOR.
    await db.insert('auditoria_local', {
      'id': 'aud_nueva',
      'actor_id': '1',
      'actor_nombre': 'A',
      'accion': 'x',
      'objeto_tipo': 't',
      'objeto_id': '2',
      'dispositivo_id': 'd',
      'hash_previo': 'hash-primera',
      'hash_propio': 'hash-segunda',
      'creada_en': '2026-12-01T09:00:00.000-05:00',
      'sincronizada': 0,
    });
    final id3 = await ldb.auditoriaInsert(
      actorId: '1',
      actorNombre: 'A',
      accion: 'tercera',
      objetoTipo: 't',
      objetoId: '3',
      dispositivoId: 'd',
    );
    final fila3 = await ldb.auditoriaPorId(id3);
    expect(fila3?['hash_previo'], 'hash-segunda',
        reason: 'la cadena cuelga de la última insertada (rowid), '
            'no de la de mayor fecha texto');
    final pendientes = await ldb.auditoriaPendientes();
    expect(pendientes.map((f) => f['id']),
        ['aud_vieja', 'aud_nueva', id3],
        reason: 'pendientes en orden de inserción');
  });
}
