// 1.50 · A2-18·B — parseo tolerante en frontera de la cola:
// payloads con ids/montos como texto encolan y reflejan igual
// que los canónicos, sin lanzar tras insertar la op.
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
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return LocalDb.instance.db;
}

void main() {
  test('queueOp cambiar_estado con cliente_id textual no lanza y '
      'aplica el reflejo optimista', () async {
    final db = await _abrirDbVacia();
    await db.insert('clientes', {
      'id': 7,
      'data': jsonEncode({'id': 7, 'estado': 'activo'}),
      'sync_seq': 1,
    });
    await LocalDb.instance.queueOp(
      opUuid: 'op-a218b-1',
      tipo: 'cambiar_estado',
      payload: {'cliente_id': '7', 'estado': 'inactivo'},
    );
    final ops = await LocalDb.instance.opsDeTipo('cambiar_estado');
    expect(ops, hasLength(1));
    final filas = await LocalDb.instance.allMirror('clientes');
    expect(filas.single['estado'], 'inactivo');
  });

  test('upsertUltimoSync acepta ids como texto y descarta lo '
      'ilegible sin tumbar la transacción', () async {
    await _abrirDbVacia();
    await LocalDb.instance.upsertUltimoSync([
      {
        'telegram_user_id': '111',
        'ultimo_sync_at': '2026-12-01T10:00:00',
        'sync_seq': '9',
      },
      {'telegram_user_id': 'no-es-numero', 'ultimo_sync_at': '2026-12-01'},
    ]);
    final filas = await LocalDb.instance.filasUltimoSync();
    expect(filas, hasLength(1));
    expect(filas.single['telegram_user_id'], 111);
    expect(filas.single['sync_seq'], 9);
  });

  test('ultimaIntencionFoto lee cliente_id textual del payload',
      () async {
    final db = await _abrirDbVacia();
    await db.insert('ops_queue', {
      'op_uuid': 'op-a218b-foto',
      'tipo': 'eliminar_foto',
      'payload': jsonEncode({'cliente_id': '7'}),
      'estado': 'pendiente',
      'creada_ts': '2026-12-01T10:00:00.000',
    });
    expect(await LocalDb.instance.ultimaIntencionFoto(7), 'eliminar');
  });
}
