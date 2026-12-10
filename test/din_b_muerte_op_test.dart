/// 1.48 · DIN-B-03 (adjudicación ADJ_DIN_B, DIN-9-01 + DIN-9-02):
/// la muerte de una op de entrega limpia ANTES del marcado
/// terminal en TODAS las ramas.
///
/// - _bumpConReversion: la limpieza corre antes de que bumpOp
///   deje la op en 'necesita_revision' (patrón GS-11a); con un
///   fallo transitorio (op viva) NO se limpia nada.
/// - El catch SA-02 de payload corrupto en _uploadUnaPorUna
///   ejecuta la misma limpieza por tipo+uuid que el 4xx antes
///   de marcar 'necesita_revision' (contrato de fuente, como
///   en corr_sync1_a04).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _tid = 111;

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
  return await LocalDb.instance.db;
}

Future<void> _sembrarOp(
  Database db, {
  required String uuid,
  required String tipo,
  Map<String, dynamic> payload = const {},
  int intentos = 0,
}) async {
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': tipo,
    'payload': jsonEncode(payload),
    'estado': 'enviada',
    'intentos': intentos,
    'creada_ts': '2026-11-11T10:00:00-04:00',
  });
}

Future<String?> _estadoOp(Database db, String uuid) async {
  final filas = await db.query('ops_queue',
      columns: ['estado'], where: 'op_uuid=?', whereArgs: [uuid]);
  return filas.single['estado'] as String?;
}

Future<void> _sembrarEntregaLocal(Database db, String uuid) async {
  await db.insert('entregas_efectivo', {
    'op_uuid': uuid,
    'entrenador_telegram_id': _tid,
    'monto_entregado': 2000,
    'fecha_habana': '2026-11-19',
    'autor_dueno_id': 735772141,
    'creada_ts': '2026-11-19T10:00:00',
    'op_ids_json': jsonEncode({
      'pagos': [501],
      'pagos_diarios': [],
      'ventas_suplementos': [],
      'servicio_ventas': [],
    }),
    'resto_sin_ids': 0,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DIN-B-03 · bump de op de entrega', () {
    late Database db;
    setUp(() async {
      db = await _abrirDbVacia();
    });

    test(
        'bump a revisión de liquidar_entrega_efectivo elimina la '
        'fila local de la entrega y deja la op en revisión',
        () async {
      await _sembrarOp(db,
          uuid: 'op-dinb03-liq',
          tipo: 'liquidar_entrega_efectivo',
          payload: {'entrenador_telegram_id': _tid});
      await _sembrarEntregaLocal(db, 'op-dinb03-liq');
      await SyncEngine.instance.bumpConReversionParaTest(
        {
          'op_uuid': 'op-dinb03-liq',
          'tipo': 'liquidar_entrega_efectivo',
          'payload': jsonEncode({'entrenador_telegram_id': _tid}),
        },
        'HTTP 422',
        httpStatus: 422,
      );
      expect(await _estadoOp(db, 'op-dinb03-liq'), 'necesita_revision');
      final filas = await db.query('entregas_efectivo',
          where: 'op_uuid = ?', whereArgs: ['op-dinb03-liq']);
      expect(filas, isEmpty,
          reason: 'la recogida local no puede seguir descontando '
              'tras la muerte de su op');
    });

    test(
        'bump transitorio (la op sobrevive en error) NO toca la '
        'fila de la entrega', () async {
      await _sembrarOp(db,
          uuid: 'op-dinb03-viva',
          tipo: 'liquidar_entrega_efectivo',
          payload: {'entrenador_telegram_id': _tid});
      await _sembrarEntregaLocal(db, 'op-dinb03-viva');
      await SyncEngine.instance.bumpConReversionParaTest(
        {
          'op_uuid': 'op-dinb03-viva',
          'tipo': 'liquidar_entrega_efectivo',
          'payload': jsonEncode({'entrenador_telegram_id': _tid}),
        },
        'HTTP 500',
        httpStatus: 500,
      );
      expect(await _estadoOp(db, 'op-dinb03-viva'), 'error');
      final filas = await db.query('entregas_efectivo',
          where: 'op_uuid = ?', whereArgs: ['op-dinb03-viva']);
      expect(filas, hasLength(1),
          reason: 'la op reintentará: su reflejo local debe '
              'seguir en pie');
    });

    test(
        'bump a revisión de anular_entrega_efectivo restaura la '
        'fila local desde el espejo', () async {
      // Local en forma ANULADA (la escribió la anulación al
      // encolarse) y espejo aún con la recogida VIVA.
      await db.insert('entregas_efectivo', {
        'op_uuid': 'ent-dinb03-anul',
        'entrenador_telegram_id': _tid,
        'monto_entregado': 2000,
        'fecha_habana': '2026-11-19',
        'autor_dueno_id': 735772141,
        'creada_ts': '2026-11-19T10:00:00',
        'op_ids_json': jsonEncode({
          'pagos': [],
          'pagos_diarios': [],
          'ventas_suplementos': [],
          'servicio_ventas': [],
        }),
        'resto_sin_ids': 0,
      });
      await db.insert('espejo_entregas_efectivo', {
        'id': 9,
        'data': jsonEncode({
          'id': 9,
          'op_uuid': 'ent-dinb03-anul',
          'entrenador_telegram_id': _tid,
          'monto_entregado': 2000,
          'fecha_habana': '2026-11-19',
          'autor_dueno_id': 735772141,
          'movimiento': 'entrega_efectivo_dueno',
          'creada_ts': '2026-11-19T10:00:00',
          'op_ids_json': jsonEncode({
            'pagos': [501],
            'pagos_diarios': [],
            'ventas_suplementos': [],
            'servicio_ventas': [],
          }),
          'resto_sin_ids': 0,
        }),
        'sync_seq': 9,
      });
      await _sembrarOp(db,
          uuid: 'op-dinb03-anul',
          tipo: 'anular_entrega_efectivo',
          payload: {'entrega_op_uuid': 'ent-dinb03-anul'});
      await SyncEngine.instance.bumpConReversionParaTest(
        {
          'op_uuid': 'op-dinb03-anul',
          'tipo': 'anular_entrega_efectivo',
          'payload': jsonEncode({'entrega_op_uuid': 'ent-dinb03-anul'}),
        },
        'HTTP 422',
        httpStatus: 422,
      );
      expect(await _estadoOp(db, 'op-dinb03-anul'), 'necesita_revision');
      final filas = await db.query('entregas_efectivo',
          where: 'op_uuid = ?', whereArgs: ['ent-dinb03-anul']);
      expect(filas, hasLength(1));
      expect(filas.single['op_ids_json'], contains('501'),
          reason: 'la anulación murió: la recogida vuelve a su '
              'forma viva desde el espejo');
    });
  });

  group('DIN-B-03 · contrato de fuente del catch SA-02', () {
    final sync = File('lib/sync.dart').readAsStringSync();

    test(
        'la limpieza por tipo+uuid va ANTES del marcado '
        'necesita_revision en la rama de payload corrupto',
        () {
      final iFn = sync.indexOf('Future<int> _uploadUnaPorUna(');
      expect(iFn, isNonNegative);
      final cuerpo = sync.substring(iFn, iFn + 12000);
      final iCatch = cuerpo.indexOf('payload_corrupto_limpieza_fallo');
      expect(iCatch, isNonNegative,
          reason: 'la rama SA-02 debe registrar el fallo de '
              'limpieza en bitácora, no tragarlo');
      final rama = cuerpo.substring(
          iCatch - 1500 < 0 ? 0 : iCatch - 1500, iCatch + 800);
      final iLimpiar = rama.indexOf('_limpiarOptimistaDeOp(op)');
      final iEliminar = rama.indexOf('eliminarEntregaEfectivoPorOp');
      final iRestaurar = rama.indexOf('_restaurarEntregaSiAnulacion(op)');
      final iMarcado = rama.indexOf("markOp(uuid, 'necesita_revision'");
      expect(iLimpiar, isNonNegative);
      expect(iEliminar, isNonNegative);
      expect(iRestaurar, isNonNegative);
      expect(iMarcado, isNonNegative);
      expect(iLimpiar, lessThan(iMarcado));
      expect(iEliminar, lessThan(iMarcado));
      expect(iRestaurar, lessThan(iMarcado));
    });

    test(
        '_bumpConReversion limpia antes del bump y no traga el '
        'fallo de limpieza en silencio', () {
      final iFn = sync.indexOf('Future<void> _bumpConReversion(');
      expect(iFn, isNonNegative);
      final cuerpo = sync.substring(iFn, iFn + 6000);
      final iPrediccion = cuerpo.indexOf('_bumpDejaraEnRevision');
      final iLimpieza = cuerpo.indexOf('_limpiarSiMuereEnRevision(op)');
      final iBump = cuerpo.indexOf('await _db.bumpOp(');
      expect(iPrediccion, isNonNegative);
      expect(iLimpieza, isNonNegative);
      expect(iBump, isNonNegative);
      expect(iLimpieza, lessThan(iBump),
          reason: 'GS-11a: limpiar primero, marcar terminal al '
              'final');
      expect(cuerpo, contains('bump_limpieza_previa_fallo'));
      expect(cuerpo, isNot(contains('} catch (_) {}\n  }')),
          reason: 'el catch vacío que tragaba la limpieza ya no '
              'cierra _bumpConReversion');
    });
  });
}
