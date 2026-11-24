/// Tests 1.39 (Argón GSYNC-TOTAL GS-11a) — las limpiezas
/// del desenlace corren ANTES del marcado terminal.
///
/// HB01-08b movió solo la reversión del vencimiento de
/// pago_mensual antes del marcado; el resto de limpiezas
/// (_limpiarOptimistaDeOp, eliminarEntregaEfectivoPorOp,
/// _restaurarEntregaSiAnulacion, revertirOptimismoReponerLote,
/// las restauraciones marcadas) corría DESPUÉS: morir entre
/// el marcado y una limpieza la perdía para siempre, porque
/// una op terminal no la reprocesa ningún barrido.
///
/// La corrección deja el marcado como último paso en las
/// ramas rechazada y necesita_revision de
/// _aplicarEstadoServidor y en el 4xx de _uploadUnaPorUna.
/// El orden en sí es estructural (se verifica leyendo el
/// código); estos cazadores fijan el desenlace completo:
/// tras el barrido, la op queda terminal Y la fila local de
/// la entrega de efectivo ya no existe (la limpieza corrió
/// dentro del mismo desenlace, no quedó pendiente de nada).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _bdVacia() async {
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
}

/// Una liquidación enviada con su fila local viva: la fila
/// descuenta el «pendiente a entregar» mientras exista.
Future<void> _sembrarLiquidacion(String uuid) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'liquidar_entrega_efectivo',
    'payload': jsonEncode({'entrenador_telegram_id': 969869611}),
    'estado': 'enviada',
    'creada_ts': '2026-11-20T09:38:00.000-04:00',
  });
  await db.insert('entregas_efectivo', {
    'op_uuid': uuid,
    'entrenador_telegram_id': 969869611,
    'monto_entregado': 1500.0,
    'fecha_habana': '2026-11-20',
    'creada_ts': '2026-11-20T09:38:00.000-04:00',
  });
}

Future<String?> _estadoOp(String uuid) async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('ops_queue',
      columns: ['estado'], where: 'op_uuid = ?', whereArgs: [uuid]);
  return rows.isEmpty ? null : rows.first['estado'] as String?;
}

Future<int> _entregasVivas(String uuid) async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('entregas_efectivo',
      where: 'op_uuid = ?', whereArgs: [uuid]);
  return rows.length;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('GS-11a: liquidación RECHAZADA — el desenlace deja '
      'la op terminal y la entrega local borrada', () async {
    await _bdVacia();
    await _sembrarLiquidacion('op-liq-rechazo');
    expect(await _entregasVivas('op-liq-rechazo'), 1);

    await SyncEngine.instance.barridoConfirmacion(
      verificar: (uuids) async => {
        'op-liq-rechazo': (
          estado: 'rechazada',
          resultado: null,
          error: 'rechazo de prueba',
        ),
      },
    );

    expect(await _estadoOp('op-liq-rechazo'), 'rechazada');
    expect(await _entregasVivas('op-liq-rechazo'), 0,
        reason: 'la limpieza de la entrega corrió dentro '
            'del desenlace, antes del marcado terminal');
  });

  test('GS-11a: liquidación EN REVISIÓN — mismo desenlace '
      'completo (op en revisión y entrega borrada)',
      () async {
    await _bdVacia();
    await _sembrarLiquidacion('op-liq-revision');
    expect(await _entregasVivas('op-liq-revision'), 1);

    await SyncEngine.instance.barridoConfirmacion(
      verificar: (uuids) async => {
        'op-liq-revision': (
          estado: 'necesita_revision',
          resultado: null,
          error: 'revisión de prueba',
        ),
      },
    );

    expect(await _estadoOp('op-liq-revision'), 'necesita_revision');
    expect(await _entregasVivas('op-liq-revision'), 0,
        reason: 'la revisión limpia el dinero optimista '
            'igual que el rechazo (precedente 1.24.2)');
  });
}
