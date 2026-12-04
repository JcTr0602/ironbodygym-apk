/// 1.44 (G-04): un gasto ANULADO no cuenta en ningún total
/// de la app (gastosDe del panel y gastosDelMes del
/// dashboard), la misma regla que resumen_dinero del bot,
/// aplicada en el mismo cambio. La fila anulada SIGUE en
/// gastosTodos (la lista la pinta tachada; borrarla del
/// espejo local rompería el rastro). Los campos nuevos
/// (categoria/metodo/nota) llegan en el blob del espejo.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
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
  return await LocalDb.instance.db;
}

int _seq = 9000;

Future<void> _gasto(Database db,
    {required int id,
    required String fecha,
    required double monto,
    bool? anulado,
    String? categoria}) async {
  await db.insert('gastos', {
    'id': id,
    'data': jsonEncode({
      'id': id,
      'fecha': fecha,
      'monto': monto,
      'concepto': 'gasto $id',
      if (categoria != null) 'categoria': categoria,
      if (anulado != null) 'anulado': anulado,
    }),
    'sync_seq': _seq++,
  });
}

void main() {
  test('gastosDe y gastosDelMes excluyen los anulados', () async {
    final db = await _abrirDbVacia();
    final hoy = hoyHabanaIso();
    final pref = hoy.substring(0, 7);
    await _gasto(db, id: 1, fecha: hoy, monto: 1000);
    await _gasto(db, id: 2, fecha: hoy, monto: 500, anulado: true);
    // Fila vieja sin el campo: no anulada, cuenta.
    await _gasto(db, id: 3, fecha: hoy, monto: 250);
    await _gasto(db, id: 4, fecha: hoy, monto: 700, anulado: false);
    expect(await gastosDe(hoy), 1950);
    expect(await gastosDelMes(pref), 1950);
    await db.close();
  });

  test('gastosTodos conserva la fila anulada y sus campos nuevos',
      () async {
    final db = await _abrirDbVacia();
    final hoy = hoyHabanaIso();
    await _gasto(db,
        id: 1, fecha: hoy, monto: 1000, anulado: true, categoria: 'Renta');
    final todos = await gastosTodos();
    final g = todos.firstWhere((r) => r['id'] == 1);
    expect(g['anulado'], isTrue);
    expect(g['categoria'], 'Renta');
    await db.close();
  });
}
