// 1.52 · FLUIDEZ a1 (auditoría de fluidez/UX, hallazgo 4) —
// el recibo de Actividad lee los pagos del cliente por la
// lectura indexada mirrorFiltrado('pagos', {'cliente_id': …})
// en vez del espejo entero filtrado en Dart. Este test fija
// el contrato de esa lectura: devuelve SOLO las filas del
// cliente pedido (con el id en forma numérica o de texto,
// normalizado como hace el resto de la casa) y ninguna otra.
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

Future<void> _pago(Database db, int id, Object clienteId) async {
  await db.insert('pagos', {
    'id': id,
    'data': jsonEncode({'id': id, 'cliente_id': clienteId}),
    'sync_seq': id,
  });
}

void main() {
  test('a1: la lectura del recibo trae solo los pagos del cliente',
      () async {
    final db = await _abrirDbVacia();
    await _pago(db, 1, 7);
    await _pago(db, 2, 8);
    await _pago(db, 3, '7'); // id en texto: la casa lo normaliza
    await _pago(db, 4, 7);
    final r = await LocalDb.instance
        .mirrorFiltrado('pagos', {'cliente_id': 7});
    expect(r.map((m) => m['id']).toList(), [1, 3, 4],
        reason: 'ni el pago del cliente 8 ni ningún otro');
    final r8 = await LocalDb.instance
        .mirrorFiltrado('pagos', {'cliente_id': 8});
    expect(r8.map((m) => m['id']).toList(), [2]);
  });
}
