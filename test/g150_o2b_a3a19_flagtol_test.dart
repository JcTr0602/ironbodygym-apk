/// 1.50 (A3a-19): `_esFiadoSinSaldar` y `esVentaSuplementoAnulada`
/// comparaban las marcas con `== 1 || == true` estrictos: una
/// marca '1'/'true' en texto divergía entre Cuentas por cobrar
/// (que ya usa flagTol) y los totales de caja. Ahora ambas
/// leen con LocalDb.flagTol.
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
  test('esVentaSuplementoAnulada acepta marcas en texto', () {
    expect(esVentaSuplementoAnulada({'anulada': '1'}), isTrue);
    expect(esVentaSuplementoAnulada({'anulado': 'true'}), isTrue);
    expect(esVentaSuplementoAnulada({'anulada': 1}), isTrue);
    expect(esVentaSuplementoAnulada({'anulada': 0}), isFalse);
    expect(esVentaSuplementoAnulada({'anulada': '0'}), isFalse);
    expect(esVentaSuplementoAnulada({}), isFalse);
  });

  test('venta con es_fiado en texto sale de ventasSuplementosCup '
      '(fiado sin saldar tolerante)', () async {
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
    var seq = 6100;
    Future<void> venta(int id, Map<String, dynamic> extra) async {
      await db.insert('ventas_suplementos', {
        'id': id,
        'data': jsonEncode({
          'id': id,
          'registrado_por': 777,
          'total': 500,
          'moneda': 'CUP',
          'entregado': 0,
          'fecha': '2026-11-05',
          ...extra,
        }),
        'sync_seq': seq++,
        'moneda': 'CUP',
      });
    }

    await venta(61, {'es_fiado': '1'}); // fiado en texto: fuera
    await venta(62, {'es_fiado': '1', 'fiado_saldado': 'true'});
    await venta(63, {});

    final cup = await ventasSuplementosCup();
    expect(cup.map((v) => v['id']), containsAll([62, 63]));
    expect(cup.map((v) => v['id']), isNot(contains(61)));
    await db.close();
  });
}
