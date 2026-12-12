/// 1.50 (A3a-18): `miTurnoHoy` sumaba `ventasSuplementosCup()`
/// sin filtrar anuladas y `comparativaEntrenadores` solo miraba
/// `anulada == 1/true` (no `anulado` ni estado 'anulada'). Con
/// el predicado canónico, una venta anulada no es cobrado del
/// turno ni venta de la comparativa.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  var seq = 5100;
  Future<Database> abrirDbVacia() async {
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

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  test('venta anulada (estado) fuera del turno y de la '
      'comparativa; la viva cuenta en ambos', () async {
    final db = await abrirDbVacia();
    const tid = 777;
    Future<void> venta(int id, Map<String, dynamic> extra) async {
      await db.insert('ventas_suplementos', {
        'id': id,
        'data': jsonEncode({
          'id': id,
          'registrado_por': tid,
          'total': 500,
          'moneda': 'CUP',
          'entregado': 0,
          'fecha': '2026-11-05',
          ...extra,
        }),
        'sync_seq': seq++,
        'moneda': 'CUP',
        'fecha': '2026-11-05',
      });
    }

    await venta(51, {'total': 300});
    await venta(52, {'estado': 'anulada'});

    final turno = await miTurnoHoy(tid, fecha: '2026-11-05');
    expect(turno.$1, 300);

    final comp = await comparativaEntrenadores('2026-11');
    final fila = comp.firstWhere(
        (f) => (f['ventas_n'] as int) > 0,
        orElse: () => <String, dynamic>{});
    expect(fila['ventas_n'], 1);
    expect(fila['ventas_cup'], 300);
    await db.close();
  });
}
