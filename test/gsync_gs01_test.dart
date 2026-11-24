/// Tests 1.39 (Argón GSYNC-TOTAL GS-01, BLOQUEANTE) — cierre
/// de la op local al resolverse su incidencia.
///
/// El defecto: la op derivada a 'necesita_revision' quedaba
/// pegada para siempre en el teléfono de origen, porque el RPC
/// vivo deriva su estado de sync_ops.resultado y nadie lo
/// reescribe cuando el dueño aprueba o descarta la incidencia.
/// La corrección cruza las ops en revisión contra el espejo
/// local de incidencias_sync (que SÍ baja la resolución) dentro
/// del barrido de confirmación, antes de preguntar al servidor.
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

Future<void> _insertarOpRevision(String uuid) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'pago_mensual',
    'payload': jsonEncode({'cliente_id': 7}),
    'estado': 'necesita_revision',
    'error': 'El servidor pidió revisión manual de esta operación.',
    'creada_ts': '2026-11-20T09:38:00.000-04:00',
  });
}

Future<void> _insertarIncidenciaEspejo({
  required String id,
  required String opUuid,
  required String estado,
  int syncSeq = 10,
}) async {
  final db = await LocalDb.instance.db;
  await db.insert('incidencias_sync', {
    'id': id,
    'data': jsonEncode({
      'id': id,
      'op_uuid': opUuid,
      'tipo': 'pago_mensual',
      'estado': estado,
      'sync_seq': syncSeq,
    }),
    'sync_seq': syncSeq,
  });
}

Future<Map<String, Object?>?> _filaOp(String uuid) async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('ops_queue',
      columns: ['estado', 'error'],
      where: 'op_uuid = ?',
      whereArgs: [uuid]);
  return rows.isEmpty ? null : rows.first;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('GS-01: incidencia APROBADA en el espejo cierra la op '
      'como aplicada sin gesto manual', () async {
    await _bdVacia();
    await _insertarOpRevision('op-rev-1');
    await _insertarIncidenciaEspejo(
        id: 'inc-1', opUuid: 'op-rev-1', estado: 'aprobada');
    expect(await LocalDb.instance.countOpsFallidas(), 1);

    List<String>? consultados;
    final res = await SyncEngine.instance.barridoConfirmacion(
      verificar: (uuids) async {
        consultados = uuids;
        // El servidor, fiel a su defecto, seguiría diciendo
        // 'necesita_revision': el cierre NO depende de él.
        return {
          'op-rev-1': (
            estado: 'necesita_revision',
            resultado: null,
            error: null
          ),
        };
      },
    );

    expect(await _filaOp('op-rev-1'), isNotNull);
    expect((await _filaOp('op-rev-1'))!['estado'], 'aplicada');
    expect(res.confirmadas, 1);
    expect(res.uuids, contains('op-rev-1'));
    // La op cerrada ni siquiera entra en la consulta en lote.
    expect(consultados ?? const [], isNot(contains('op-rev-1')));
    // La señal de fallo se apaga: nada cuenta como fallida.
    expect(await LocalDb.instance.countOpsFallidas(), 0);
  });

  test('GS-01: incidencia DESCARTADA en el espejo cierra la op '
      'como rechazada con el motivo definitivo HB01R-01',
      () async {
    await _bdVacia();
    await _insertarOpRevision('op-rev-2');
    await _insertarIncidenciaEspejo(
        id: 'inc-2', opUuid: 'op-rev-2', estado: 'descartada');

    final res = await SyncEngine.instance.barridoConfirmacion(
      verificar: (uuids) async => {},
    );

    final fila = await _filaOp('op-rev-2');
    expect(fila, isNotNull);
    expect(fila!['estado'], 'rechazada');
    expect('${fila['error']}', contains('descartada por el dueño'));
    expect('${fila['error']}', contains('descarte es definitivo'));
    expect(res.uuids, contains('op-rev-2'));
    // Como toda rechazada, cuenta hasta que el dueño la
    // reconoce — pero AHORA el reconocimiento es posible:
    // en 'necesita_revision' marcarOpRechazadaReconocida la
    // rechazaba por diseño y el rojo era eterno (el defecto).
    expect(await LocalDb.instance.countOpsFallidas(), 1);
    expect(
        await LocalDb.instance.marcarOpRechazadaReconocida('op-rev-2'),
        isTrue);
    expect(await LocalDb.instance.countOpsFallidas(), 0);
  });

  test('GS-01: incidencia aún PENDIENTE en el espejo no cierra '
      'la op: sigue en revisión', () async {
    await _bdVacia();
    await _insertarOpRevision('op-rev-3');
    await _insertarIncidenciaEspejo(
        id: 'inc-3', opUuid: 'op-rev-3', estado: 'pendiente');

    final res = await SyncEngine.instance.barridoConfirmacion(
      verificar: (uuids) async => {
        'op-rev-3': (
          estado: 'necesita_revision',
          resultado: null,
          error: null
        ),
      },
    );

    expect((await _filaOp('op-rev-3'))!['estado'], 'necesita_revision');
    expect(res.confirmadas, 0);
    expect(await LocalDb.instance.countOpsFallidas(), 1);
  });

  test('GS-01: sin fila en el espejo, la op en revisión queda '
      'como estaba (el servidor manda)', () async {
    await _bdVacia();
    await _insertarOpRevision('op-rev-4');

    final res = await SyncEngine.instance.barridoConfirmacion(
      verificar: (uuids) async => {
        'op-rev-4': (
          estado: 'necesita_revision',
          resultado: null,
          error: null
        ),
      },
    );

    expect((await _filaOp('op-rev-4'))!['estado'], 'necesita_revision');
    expect(res.confirmadas, 0);
  });

  test('GS-01: el cierre desde el espejo no depende de que la '
      'consulta al servidor funcione', () async {
    await _bdVacia();
    await _insertarOpRevision('op-rev-5');
    await _insertarIncidenciaEspejo(
        id: 'inc-5', opUuid: 'op-rev-5', estado: 'aprobada');

    final res = await SyncEngine.instance.barridoConfirmacion(
      verificar: (uuids) async => throw Exception('sin red (fake)'),
    );

    expect((await _filaOp('op-rev-5'))!['estado'], 'aplicada');
    expect(res.confirmadas, 1);
  });
}
