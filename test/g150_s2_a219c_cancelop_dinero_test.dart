// 1.50 (A2-19·C): si la reversión de un efecto de DINERO
// falla, cancelOp NO cancela la op: la escala a revisión,
// deja registro persistente y devuelve false. La
// cancelación sana sigue como siempre.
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
  test('reversión de dinero fallida: la op no se cancela, queda '
      'en revisión y hay registro persistente', () async {
    final db = await _abrirDbVacia();
    final ldb = LocalDb.instance;
    await ldb.queueOp(
        opUuid: 'liq-1',
        tipo: 'liquidar_entrega_efectivo',
        payload: {'monto': 100});
    // Fallo de BD sembrado: la tabla del efecto no existe.
    await db.execute('DROP TABLE entregas_efectivo');

    expect(await ldb.cancelOp('liq-1'), isFalse);

    final ops = await db.query('ops_queue',
        where: 'op_uuid=?', whereArgs: ['liq-1']);
    expect(ops, hasLength(1),
        reason: 'la op NO desaparece: su efecto no se revirtió');
    expect(ops.single['estado'], 'necesita_revision',
        reason: 'escalada a revisión del dueño');
    final registro = await ldb.getMeta('error_reversion_op_muerta');
    expect(registro, isNotNull);
    expect(jsonDecode(registro!)['op_uuid'], 'liq-1');
  });

  test('cancelación sana de una op sin efectos de dinero', () async {
    await _abrirDbVacia();
    final ldb = LocalDb.instance;
    await ldb.queueOp(
        opUuid: 'ok-1', tipo: 'ajuste', payload: {'clave': 'x'});
    expect(await ldb.cancelOp('ok-1'), isTrue);
    final ops = await ldb.opsDeTipo('ajuste');
    expect(ops.where((o) => o['op_uuid'] == 'ok-1'), isEmpty);
  });
}
