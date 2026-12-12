// 1.50 · A2-20·A — registrarEnvioTransferencia: transacción
// y ventana de dedup 0<=diff<60 (el sello del futuro no suprime).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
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
  return LocalDb.instance.db;
}

void main() {
  test('A: doble toque inmediato = una fila; sello del futuro '
      'NO suprime el registro', () async {
    final db = await _abrirDbVacia();
    final ldb = LocalDb.instance;
    await ldb.registrarEnvioTransferencia(
        tarjeta: 'Bandec', movil: '51234567', canal: 'app');
    await ldb.registrarEnvioTransferencia(
        tarjeta: 'Bandec', movil: '51234567', canal: 'app');
    var filas = await ldb.listarEnviosTransferencia();
    expect(filas, hasLength(1), reason: 'dedup de 60 s intacto');
    // Sello una hora en el futuro (reloj que estuvo adelantado).
    final futuro = isoHabana(ahoraHabana().add(const Duration(hours: 1)));
    await db.update('envios_transferencia', {'enviada_ts': futuro});
    await ldb.registrarEnvioTransferencia(
        tarjeta: 'Bandec', movil: '51234567', canal: 'app');
    filas = await ldb.listarEnviosTransferencia();
    expect(filas, hasLength(2),
        reason: 'diff negativo ya no cuenta como «dentro de 60 s»');
  });}
