// 1.50 · A6c-26 — reemplazarMedicionPendiente: cancelación
// de la op original + alta de la corregida en UNA
// transacción, validando antes. Si la validación falla, la
// op original (única copia local) sobrevive intacta.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/mediciones_cliente.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _preparar() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  try {
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  } catch (_) {}
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  for (final sufijo in ['', '-wal', '-shm']) {
    try {
      await File('$dbPath$sufijo').delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<List<Map<String, dynamic>>> _opsMedicion() async {
  final d = await LocalDb.instance.db;
  final filas = await d.query('ops_queue',
      where: "tipo='registrar_medicion_cliente'");
  return [
    for (final f in filas)
      jsonDecode('${f['payload']}') as Map<String, dynamic>,
  ];
}

void main() {
  test('reemplazo válido: la op vieja muere y nace la corregida', () async {
    await _preparar();
    await LocalDb.instance.queueOp(
      opUuid: 'op-original-26',
      tipo: 'registrar_medicion_cliente',
      payload: {
        'medicion_id': 'med-original-26',
        'cliente_id': 55,
        'fecha_medicion': '2026-12-01',
        'medidas': {'peso_kg': 90.0},
        'registrado_por': 111,
      },
    );
    final eraPendiente = await reemplazarMedicionPendiente(
      clienteId: 55,
      medicionIdAnterior: 'med-original-26',
      medidas: {'peso_kg': 91.5},
    );
    expect(eraPendiente, isTrue);
    final ops = await _opsMedicion();
    expect(ops, hasLength(1));
    expect(ops.single['medicion_id'], isNot('med-original-26'));
    expect((ops.single['medidas'] as Map)['peso_kg'], 91.5);
  });

  test('validación fallida: la op original sobrevive intacta', () async {
    await _preparar();
    await LocalDb.instance.queueOp(
      opUuid: 'op-original-27',
      tipo: 'registrar_medicion_cliente',
      payload: {
        'medicion_id': 'med-original-27',
        'cliente_id': 55,
        'fecha_medicion': '2026-12-01',
        'medidas': {'peso_kg': 90.0},
        'registrado_por': 111,
      },
    );
    await expectLater(
      reemplazarMedicionPendiente(
        clienteId: 55,
        medicionIdAnterior: 'med-original-27',
        medidas: {'peso_kg': -3},
      ),
      throwsA(anything),
    );
    final ops = await _opsMedicion();
    expect(ops, hasLength(1));
    expect(ops.single['medicion_id'], 'med-original-27');
  });
}
