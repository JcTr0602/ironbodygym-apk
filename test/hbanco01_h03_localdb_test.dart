/// H-03 de Argón sobre la 1.38 (adjudicado CONFIRMADO el
/// 2026-11-22) — pata 2 y persistencia, a nivel de LocalDb:
///
/// - H03-L1: el resultado trae la clave `pagado_hasta`
///   PRESENTE con valor null (el servidor dice
///   autoritativamente «sin vencimiento»: el cliente Casa
///   sin pagos previos). NO es 'sin_dato': la reconciliación
///   revierte el optimista a null y limpia el sello, sin
///   depender del refresco puntual.
/// - H03-L2: el mismo caso por la vía completa del barrido
///   de confirmación: la op queda 'aplicada', el espejo sin
///   vencimiento fantasma y la anotación del refresco (el
///   flag Casa vive más allá del vencimiento) nace DURABLE.
/// - H03-L3 (guarda): la clave AUSENTE sigue siendo
///   'sin_dato' y NO revierte nada: lo resuelve la red.
/// - H03-L4 (guarda): null autoritativo pero el espejo ya
///   se movió por otra vía (no es la pintura de esta op) →
///   'omitido': no se pisa el vencimiento ajeno.
/// - H03-L5: el conjunto durable de refrescos pendientes
///   (meta) anota, lee y retira con idempotencia.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<Database> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'test_hbanco01_h03_localdb.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return LocalDb.instance.db;
}

int _seq = 9200;

Future<void> _espejoCliente(
    Database db, int cid, String? pagadoHasta) async {
  await db.insert('clientes', {
    'id': cid,
    'data': jsonEncode({
      'id': cid,
      'nombre': 'Cliente H03 $cid',
      'pagado_hasta': pagadoHasta,
    }),
    'sync_seq': _seq++,
  });
}

/// Pinta el optimista como el preview de cobro: espejo +
/// sello de procedencia de ESTA op.
Future<void> _pintarOptimista(int cid, String uuid, String optimista) async {
  await LocalDb.instance.updateMirrorPagadoHasta(cid, optimista);
  await LocalDb.instance.registrarProcedenciaPago(cid, uuid);
}

Future<Map<String, dynamic>> _filaCliente(int cid) async {
  final filas = await LocalDb.instance.mirrorPorIds('clientes', [cid]);
  return filas.single;
}

Map<String, dynamic> _opCasa(String uuid, int cid) => {
      'op_uuid': uuid,
      'tipo': 'pago_mensual',
      'payload': jsonEncode({
        'cliente_id': cid,
        'monto': 2000,
        'metodo': 'efectivo',
        'periodo': 'mensual',
        'meses': 1,
        'fecha': '2026-11-21',
        'pagado_hasta': '2026-12-20',
        'pagado_hasta_anterior': '2026-11-20',
      }),
    };

void main() {
  LocalDb.nombreArchivoDbForzado = 'test_hbanco01_h03_localdb.db';

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'http://127.0.0.1:9', publishableKey: 'dummy');
  });

  tearDownAll(() {
    LocalDb.nombreArchivoDbForzado = null;
  });

  test('H03-L1: pagado_hasta presente con null revierte el '
      'optimista y limpia el sello (no es sin_dato)', () async {
    final db = await _abrirDbVacia();
    const cid = 511;
    const uuid = 'h03-l1';
    await _espejoCliente(db, cid, '2026-11-20');
    await _pintarOptimista(cid, uuid, '2026-12-20');

    final desenlace =
        await LocalDb.instance.reconciliarPagadoHastaSinEscrituraDeOp(
      _opCasa(uuid, cid),
      {'casa_sin_cargo': true, 'pagado_hasta': null},
    );

    expect(desenlace, 'reconciliado',
        reason: 'la clave presente con null es el autoritativo '
            '«sin vencimiento», no ausencia de dato');
    final fila = await _filaCliente(cid);
    expect(fila['pagado_hasta'], isNull,
        reason: 'el vencimiento fantasma se revierte a null '
            'sin esperar al refresco puntual');
    expect(fila['ultimo_pago_op_uuid'], isNull,
        reason: 'el sello de la op sin escritura no sobrevive');
    await db.close();
  });

  test('H03-L2: por el barrido, casa_sin_cargo con '
      'pagado_hasta null deja el espejo limpio y la '
      'anotación nace durable', () async {
    final db = await _abrirDbVacia();
    const cid = 512;
    const uuid = 'h03-l2';
    await _espejoCliente(db, cid, '2026-11-20');
    await _pintarOptimista(cid, uuid, '2026-12-20');
    await db.insert('ops_queue', {
      'op_uuid': uuid,
      'tipo': 'pago_mensual',
      'payload': _opCasa(uuid, cid)['payload'],
      'estado': 'enviada',
      'creada_ts': '2026-11-21T10:00:00-04:00',
    });

    await SyncEngine.instance.barridoConfirmacion(
      verificar: (uuids) async => {
        for (final u in uuids)
          u: (
            estado: 'aplicada',
            resultado: {
              'ok': true,
              'resultado': {
                'cliente_id': cid,
                'casa_sin_cargo': true,
                'pagado_hasta': null,
              },
            },
            error: null,
          ),
      },
    );

    final ops = await db.query('ops_queue',
        columns: ['estado'], where: 'op_uuid=?', whereArgs: [uuid]);
    expect('${ops.single['estado']}', 'aplicada');
    final fila = await _filaCliente(cid);
    expect(fila['pagado_hasta'], isNull,
        reason: 'Casa sin pagos previos: su vencimiento ES '
            'null y el espejo lo refleja en el acto');
    expect(fila['ultimo_pago_op_uuid'], isNull);
    // El flag Casa vive más allá del vencimiento: el
    // refresco puntual sigue anotado, y ahora DURABLE.
    expect(await LocalDb.instance.refrescosSinEscrituraPendientes(),
        contains(cid),
        reason: 'la anotación persiste en meta desde que nace');
    expect(
        SyncEngine.instance.refrescoSinEscrituraPendientesParaTest,
        contains(cid));
    await db.close();
  });

  test('H03-L3 (guarda): la clave ausente sigue siendo '
      'sin_dato y no revierte nada', () async {
    final db = await _abrirDbVacia();
    const cid = 513;
    const uuid = 'h03-l3';
    await _espejoCliente(db, cid, '2026-11-20');
    await _pintarOptimista(cid, uuid, '2026-12-20');

    final desenlace =
        await LocalDb.instance.reconciliarPagadoHastaSinEscrituraDeOp(
      _opCasa(uuid, cid),
      {'duplicado': true},
    );

    expect(desenlace, 'sin_dato');
    final fila = await _filaCliente(cid);
    expect(fila['pagado_hasta'], '2026-12-20',
        reason: 'sin dato autoritativo no se toca el espejo: '
            'lo resuelve la red del refresco puntual');
    expect(fila['ultimo_pago_op_uuid'], uuid);
    await db.close();
  });

  test('H03-L4 (guarda): null autoritativo con el espejo '
      'movido por otra vía → omitido, no se pisa lo ajeno',
      () async {
    final db = await _abrirDbVacia();
    const cid = 514;
    const uuid = 'h03-l4';
    await _espejoCliente(db, cid, '2026-11-20');
    // Otra vía (un pull posterior) ya puso SU vencimiento,
    // sin sello de esta op.
    await LocalDb.instance.updateMirrorPagadoHasta(cid, '2027-02-01');

    final desenlace =
        await LocalDb.instance.reconciliarPagadoHastaSinEscrituraDeOp(
      _opCasa(uuid, cid),
      {'casa_sin_cargo': true, 'pagado_hasta': null},
    );

    expect(desenlace, 'omitido');
    final fila = await _filaCliente(cid);
    expect(fila['pagado_hasta'], '2027-02-01',
        reason: 'el vencimiento vigente no es la pintura de '
            'esta op: revertirlo a null pisaría un dato bueno');
    await db.close();
  });

  test('H03-L5: el conjunto durable anota, lee y retira '
      'con idempotencia', () async {
    final db = await _abrirDbVacia();
    final local = LocalDb.instance;
    expect(await local.refrescosSinEscrituraPendientes(), isEmpty);

    await local.anotarRefrescoSinEscrituraPendiente(601);
    await local.anotarRefrescoSinEscrituraPendiente(602);
    await local.anotarRefrescoSinEscrituraPendiente(601);
    expect(await local.refrescosSinEscrituraPendientes(), {601, 602},
        reason: 'la lectura sale de la meta (durable), no de '
            'ninguna foto en RAM');

    await local.quitarRefrescoSinEscrituraPendiente(601);
    expect(await local.refrescosSinEscrituraPendientes(), {602});
    await local.quitarRefrescoSinEscrituraPendiente(601);
    expect(await local.refrescosSinEscrituraPendientes(), {602},
        reason: 'retirar dos veces es un no-op, no un error');
    await db.close();
  });
}
