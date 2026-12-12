// 1.50 · A2-19·A + A2-17·B — los mutadores RMW del JSON del
// espejo envuelven lectura-modificación-escritura en una
// transacción: mutaciones concurrentes sobre campos distintos
// del mismo cliente NO se pisan.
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
  test('CuentaCasa + Protegido + Teléfono concurrentes: '
      'sobreviven los tres cambios', () async {
    final db = await _abrirDbVacia();
    await db.insert('clientes', {
      'id': 7,
      'data': jsonEncode({'id': 7, 'nombre': 'Ana'}),
      'sync_seq': 1,
    });
    final ldb = LocalDb.instance;
    await Future.wait([
      ldb.updateMirrorCuentaCasa(7, activar: true, motivo: 'familia'),
      ldb.updateMirrorProtegido(7, activar: true),
      ldb.updateMirrorTelefono(7, '51234567'),
      ldb.updateMirrorBasico(7, {'carnet': '12345678901'}),
      ldb.updateMirrorTarifaTransferencia(7, 4500),
      ldb.updateMirrorEstado(7, 'inactivo'),
    ]);
    final filas = await ldb.allMirror('clientes');
    final c = filas.single;
    expect(c['cuenta_casa'], 1);
    expect(c['protegido'], 1);
    expect(c['telefono'], '51234567');
    expect(c['carnet'], '12345678901');
    expect(c['tarifa_especial_transferencia'], 4500);
    expect(c['estado'], 'inactivo');
  });
}
