/// 1.50 (A3b-28): `cobradoAyer` no excluía cuentas de prueba
/// en pagos y el conteo de «nuevos» de `resumenSemanal` no
/// aplicaba esClienteDePrueba (nuevosEsteMes sí). Alineados.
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
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('cobradoAyer sin el pago de prueba; resumenSemanal '
      'sin el alta de prueba', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    final db = await LocalDb.instance.db;
    final hoy = hoyHabanaIso();
    final ayer = sumarDiasIso(hoy, -1);
    var seq = 14100;
    Future<void> cliente(int id, String tel, String creado) async {
      await db.insert('clientes', {
        'id': id,
        'data': jsonEncode({
          'id': id,
          'nombre': 'Cliente $id',
          'telefono': tel,
          'estado': 'activo',
          'creado': creado,
        }),
        'sync_seq': seq++,
      });
    }

    // Alta de esta semana: uno real y uno de prueba
    // (teléfono del rango de banco 500000xx).
    await cliente(31, '55551122', hoy);
    await cliente(32, '50000032', hoy);
    Future<void> pago(int id, int clienteId, double monto) async {
      await db.insert('pagos', {
        'id': id,
        'data': jsonEncode({
          'id': id,
          'cliente_id': clienteId,
          'monto': monto,
          'metodo': 'efectivo',
          'fecha': ayer,
        }),
        'sync_seq': seq++,
        'fecha': ayer,
        'cliente_id': clienteId,
      });
    }

    await pago(41, 31, 2000);
    await pago(42, 32, 9000); // de prueba: no es cobrado ayer

    expect(await cobradoAyer(), 2000);
    final res = await resumenSemanal();
    expect(res['nuevos'], 1);
    await db.close();
  });
}
