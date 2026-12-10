/// Carril corr139-tienda · Nº80 (G4-03): un suplemento
/// inactivo o eliminado NO se puede vender — la transacción
/// `registrarVentaSuplemento` lo rechaza dentro, sin tocar
/// stock ni encolar la op.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _sembrar(int id, Map<String, dynamic> extra) =>
    LocalDb.instance.upsertMirror('suplementos', id, {
      'id': id,
      'nombre': 'Suplemento $id',
      'precio_oficial': 100,
      'stock': 10,
      'moneda': 'CUP',
      'activo': 1,
      ...extra,
    }, id);

Future<int> _stockDe(int id) async {
  final d = await LocalDb.instance.db;
  final rows = await d.query('suplementos',
      columns: ['data'], where: 'id = ?', whereArgs: [id], limit: 1);
  final data =
      jsonDecode(rows.first['data'] as String) as Map<String, dynamic>;
  return (data['stock'] as num).toInt();
}

Future<int> _opsVenta() async {
  final d = await LocalDb.instance.db;
  final ops = await d.query('ops_queue',
      where: "tipo = 'venta_suplemento'");
  return ops.length;
}

Future<Object?> _intentarVenta(int id) async {
  try {
    await registrarVentaSuplemento(
      metodoPago: 'efectivo',
      suplementoId: id,
      cantidad: 1,
      precioOficial: 100,
      precioVenta: 100,
      moneda: 'CUP',
      compradorTipo: 'externo',
      compradorNombre: 'Externo',
    );
    return null;
  } catch (e) {
    return e;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  test('inactivo (activo = 0): la venta rebota, el stock no '
      'se toca y no se encola op', () async {
    await _sembrar(1, {'activo': 0});
    final e = await _intentarVenta(1);
    expect(e, isNotNull);
    expect('$e', contains('inactivo'));
    expect(await _stockDe(1), 10);
    expect(await _opsVenta(), 0);
  });

  test('eliminado (eliminado = 1) aunque figure activo: '
      'también rebota', () async {
    await _sembrar(2, {'eliminado': 1});
    final e = await _intentarVenta(2);
    expect(e, isNotNull);
    expect(await _stockDe(2), 10);
    expect(await _opsVenta(), 0);
  });

  test('activo y no eliminado: la venta pasa (control)',
      () async {
    await _sembrar(3, {});
    final e = await _intentarVenta(3);
    expect(e, isNull);
    expect(await _stockDe(3), 9);
    expect(await _opsVenta(), 1);
  });
}
