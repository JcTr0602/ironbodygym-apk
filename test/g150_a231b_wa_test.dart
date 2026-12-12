// 1.50 · A2-31·B — marcar/desmarcarAvisoWaContactado escribe
// la fila de la Bandeja y el registro único en una sola
// transacción: ambas superficies quedan de acuerdo.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('marcar vencimiento: fila + meta avisado_* a la vez; '
      'desmarcar retira ambas', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    final d = await LocalDb.instance.db;
    final ldb = LocalDb.instance;
    await d.insert('clientes', {
      'id': 7,
      'data': jsonEncode({'id': 7, 'pagado_hasta': '2027-01-01'}),
      'sync_seq': 1,
    });
    final hoy = hoyHabanaIso();
    await ldb.marcarAvisoWaContactado(7, 'vencido', hoy);
    var claves = await ldb.avisosWaContactados(hoy);
    expect(claves, contains('vencido_7'));
    expect(await ldb.getMeta('avisado_7'), isNotNull,
        reason: 'el registro único nació en la misma transacción');
    await ldb.desmarcarAvisoWaContactado(7, 'vencido', hoy);
    claves = await ldb.avisosWaContactados(hoy);
    expect(claves, isNot(contains('vencido_7')));
    expect(await ldb.getMeta('avisado_7'), isNull);
  });
}
