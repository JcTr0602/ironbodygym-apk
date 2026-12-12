// 1.50 · A2-16·B — ventas (servicios y suplementos) adoptan la
// ventana ±1 + filtro fino Habana de pagos: una venta cuya
// columna fecha (UTC) cae un día después de su día de negocio
// Habana pertenece a su día Habana.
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

// 01:00 UTC del 2 = 20:00 Habana del 1: día de negocio 2026-03-01.
const _fechaBorde = '2026-03-02T01:00:00.000Z';

void main() {
  test('servicio_ventas: la fila de borde entra en su día Habana',
      () async {
    final db = await _abrirDbVacia();
    await db.insert('servicio_ventas', {
      'id': 1,
      'fecha': '2026-03-02', // columna: fecha escrita (10 chars)
      'data': jsonEncode({'id': 1, 'fecha': _fechaBorde}),
      'sync_seq': 1,
    });
    await db.insert('servicio_ventas', {
      'id': 2,
      'fecha': '2026-03-05',
      'data': jsonEncode({'id': 2, 'fecha': '2026-03-05T12:00:00.000Z'}),
      'sync_seq': 2,
    });
    final delDia =
        await LocalDb.instance.servicioVentasPorFiltro(fecha: '2026-03-01');
    expect(delDia.map((r) => r['id']), [1]);
    final delMes = await LocalDb.instance
        .servicioVentasPorFiltro(fechaPrefijo: '2026-03');
    expect(delMes.map((r) => r['id']), containsAll([1, 2]));
  });

  test('ventas_suplementos: la fila de borde entra en su día Habana',
      () async {
    final db = await _abrirDbVacia();
    await db.insert('ventas_suplementos', {
      'id': 1,
      'fecha': '2026-03-02', // columna: fecha escrita (10 chars)
      'data': jsonEncode({'id': 1, 'fecha': _fechaBorde}),
      'sync_seq': 1,
    });
    final delDia = await LocalDb.instance
        .ventasSuplementosPorFiltro(fecha: '2026-03-01');
    expect(delDia.map((r) => r['id']), [1]);
  });
}
