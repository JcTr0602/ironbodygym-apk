// 1.50 (A2-18·C): reconciliarPagadoHastaSinEscrituraDeOp
// es todo-o-nada en transacción: el «no aplica» benigno
// sigue desenlazando 'omitido', pero un fallo de BD/disco
// propaga, revierte y desenlaza 'error_bd' con registro
// persistente — nunca se disfraza de 'omitido'.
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
  test('fallo de BD (sin tabla clientes): error_bd + registro '
      'persistente, no omitido', () async {
    final db = await _abrirDbVacia();
    await db.execute('DROP TABLE clientes');
    final desenlace =
        await LocalDb.instance.reconciliarPagadoHastaSinEscrituraDeOp(
      {
        'op_uuid': 'a218c-1',
        'tipo': 'pago_mensual',
        'payload': jsonEncode({
          'cliente_id': 99,
          'pagado_hasta': '2026-12-20',
        }),
      },
      {'duplicado': true, 'pagado_hasta': '2026-11-20'},
    );
    expect(desenlace, 'error_bd');
    final registro =
        await LocalDb.instance.getMeta('error_reconciliacion_pagado_hasta');
    expect(registro, isNotNull);
    expect(jsonDecode(registro!)['op_uuid'], 'a218c-1');
  });

  test('sin payload válido: omitido benigno, sin registro de error',
      () async {
    await _abrirDbVacia();
    final desenlace =
        await LocalDb.instance.reconciliarPagadoHastaSinEscrituraDeOp(
      {'op_uuid': 'a218c-2', 'tipo': 'pago_mensual', 'payload': 'no-json'},
      {'duplicado': true, 'pagado_hasta': '2026-11-20'},
    );
    expect(desenlace, 'omitido');
    expect(
        await LocalDb.instance
            .getMeta('error_reconciliacion_pagado_hasta'),
        isNull);
  });
}
