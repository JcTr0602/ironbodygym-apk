/// H-BANCO-01 (app, c2′) — cierres sin escritura del servidor.
///
/// El defecto (adjudicación en
/// `~/workspace/cola-123/gestion/138_hbanco01/ADJUDICACION.md`):
/// un cierre 'aplicada' con marca de sin-escritura
/// (`duplicado`, `casa_sin_cargo`, `sin_cambios`) no escribía
/// nada en el servidor, ningún pull traía la verdad y el
/// optimista local quedaba pegado para siempre.
///
/// Casos de la adjudicación (§C, test de regresión):
/// 1. `regalar_mes_cumpleanos` 'aplicada' con `sin_cambios`
///    → los +30 se revierten DESDE EL RESULTADO y la meta
///    anual queda coherente (no bloquea un regalo legítimo
///    posterior).
/// 2. `pago_mensual` con el sobre `necesita_revision` de
///    (c1) → op en necesita_revision, pagado_hasta
///    autoritativo, sin sello de procedencia residual ni
///    residuo en las sumas de caja (la op sale de
///    `pendingOpsLectura`).
///
/// Se prueban por la costura del barrido de confirmación
/// (el camino real que cierra las ops), como YS-3.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/errores_sync.dart';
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
  final dbPath = p.join(dir, 'ironbody.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return await LocalDb.instance.db;
}

Future<void> _sembrarCliente(
  Database db, {
  required int id,
  required String pagadoHasta,
  required String opUuid,
}) async {
  await db.insert('clientes', {
    'id': id,
    'data': jsonEncode({
      'id': id,
      'nombre': 'Cliente H-BANCO-01 $id',
      'pagado_hasta': pagadoHasta,
      'ultimo_pago_op_uuid': opUuid,
    }),
    'sync_seq': 5,
  });
}

Future<void> _sembrarOp(
  Database db, {
  required String uuid,
  required String tipo,
  required Map<String, dynamic> payload,
}) async {
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': tipo,
    'payload': jsonEncode(payload),
    'estado': 'enviada',
    'creada_ts': '2026-11-21T10:00:00-04:00',
  });
}

Future<Map<String, dynamic>> _cliente(Database db, int id) async {
  final filas = await LocalDb.instance.mirrorPorIds('clientes', [id]);
  return filas.single;
}

Future<Map<String, dynamic>> _op(Database db, String uuid) async {
  final filas =
      await db.query('ops_queue', where: 'op_uuid=?', whereArgs: [uuid]);
  return filas.single;
}

Future<void> _barrer(String estado, dynamic resultado) async {
  await SyncEngine.instance.barridoConfirmacion(
    verificar: (uuids) async => {
      for (final u in uuids)
        u: (estado: estado, resultado: resultado, error: null),
    },
  );
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    // ignore: deprecated_member_use
    await Supabase.initialize(url: 'http://127.0.0.1:9', publishableKey: 'dummy');
  });

  test(
      'caso 1: regalar_mes_cumpleanos aplicada con sin_cambios '
      'revierte los +30 desde el resultado y libera la meta anual',
      () async {
    final db = await _abrirDbVacia();
    const cid = 255;
    const uuid = 'op-hbanco01-regalo';
    // Espejo optimista: anterior 2026-12-20, pintado +30.
    await _sembrarCliente(db,
        id: cid, pagadoHasta: '2027-01-19', opUuid: uuid);
    await _sembrarOp(db, uuid: uuid, tipo: 'regalar_mes_cumpleanos', payload: {
      'cliente_id': cid,
      'fecha': '2026-11-21',
    });
    await LocalDb.instance.setMeta(
        'regalo_cumple_${cid}_2026',
        jsonEncode({'anterior': '2026-12-20', 'nuevo': '2027-01-19'}));

    await _barrer('aplicada', {
      'ok': true,
      'resultado': {
        'sin_cambios': true,
        'motivo': 'regalo_anual_existente',
        'cliente_id': cid,
        'pagado_hasta': '2026-12-20',
      },
    });

    expect((await _op(db, uuid))['estado'], 'aplicada');
    final c = await _cliente(db, cid);
    expect(c['pagado_hasta'], '2026-12-20',
        reason: 'el +30 fantasma siguió pintado en el espejo');
    expect(c['ultimo_pago_op_uuid'], isNull,
        reason: 'el sello de procedencia quedó nombrando a una op muerta');
    expect(await LocalDb.instance.getMeta('regalo_cumple_${cid}_2026'),
        isNull,
        reason: 'la meta anual fantasma seguiría bloqueando un '
            'regalo legítimo posterior en este teléfono');
    await db.close();
  });

  test(
      'caso 1b: la guarda no pisa si otra op posterior ya pintó '
      'el vencimiento', () async {
    final db = await _abrirDbVacia();
    const cid = 257;
    const uuid = 'op-hbanco01-regalo-tarde';
    // El espejo ya lo pintó OTRA op posterior (procedencia ajena).
    await _sembrarCliente(db,
        id: cid, pagadoHasta: '2027-02-18', opUuid: 'op-posterior');
    await _sembrarOp(db, uuid: uuid, tipo: 'regalar_mes_cumpleanos', payload: {
      'cliente_id': cid,
      'fecha': '2026-11-21',
    });

    final r = await SyncEngine.instance.reconciliarSinEscrituraParaTest(
      {
        'op_uuid': uuid,
        'tipo': 'regalar_mes_cumpleanos',
        'payload': jsonEncode({'cliente_id': cid, 'fecha': '2026-11-21'}),
      },
      {
        'ok': true,
        'resultado': {
          'sin_cambios': true,
          'cliente_id': cid,
          'pagado_hasta': '2026-12-20',
        },
      },
    );
    expect(r.esSinEscritura, isTrue);
    expect(r.reconciliado, isFalse);
    expect(r.necesitaRefresco, isFalse,
        reason: 'pisar o refrescar aquí machacaría el valor de la '
            'op posterior');
    final c = await _cliente(db, cid);
    expect(c['pagado_hasta'], '2027-02-18');
    expect(c['ultimo_pago_op_uuid'], 'op-posterior');
    await db.close();
  });

  test(
      'caso 2: pago_mensual con el sobre necesita_revision de c1 '
      'deja la op en revisión, el pagado_hasta autoritativo y sin '
      'residuos', () async {
    final db = await _abrirDbVacia();
    const cid = 256;
    const uuid = 'op-hbanco01-pago-dup';
    await _sembrarCliente(db,
        id: cid, pagadoHasta: '2027-01-19', opUuid: uuid);
    await _sembrarOp(db, uuid: uuid, tipo: 'pago_mensual', payload: {
      'cliente_id': cid,
      'monto': 2000,
      'metodo': 'efectivo',
      'pagado_hasta': '2027-01-19',
      'pagado_hasta_anterior': '2026-12-20',
    });
    // Antes del cierre, la op viva SÍ alimenta las sumas derivadas.
    expect(
        (await LocalDb.instance.pendingOpsLectura())
            .any((o) => o['op_uuid'] == uuid),
        isTrue);

    const motivoServidor = 'Cobro repetido el mismo día: ya hay un '
        'pago igual de este cliente hoy y no se cobró dos veces; '
        'lo está revisando el dueño';
    await _barrer('necesita_revision', {
      'ok': false,
      'error': motivoServidor,
      'necesita_revision': true,
      'resultado': {
        'duplicado': true,
        'cliente_id': cid,
        'pagado_hasta': '2026-12-20',
        'monto': 2000,
      },
    });

    final op = await _op(db, uuid);
    expect(op['estado'], 'necesita_revision');
    expect('${op['error']}', contains('Cobro repetido'));
    final c = await _cliente(db, cid);
    expect(c['pagado_hasta'], '2026-12-20',
        reason: 'el espejo debe mostrar el autoritativo, no el '
            'optimista del cobro duplicado');
    expect(c['ultimo_pago_op_uuid'], isNull,
        reason: 'quedó sello de procedencia residual de la op '
            'en revisión');
    expect(
        (await LocalDb.instance.pendingOpsLectura())
            .any((o) => o['op_uuid'] == uuid),
        isFalse,
        reason: 'la op en revisión seguiría contando en las sumas '
            'derivadas de caja');
    await db.close();
  });

  test('traducción propia del motivo de c1 en «Qué falló»', () {
    final e = explicacionOp(
      estado: 'necesita_revision',
      error: 'Cobro repetido el mismo día: ya hay un pago igual '
          'de este cliente hoy y no se cobró dos veces; lo está '
          'revisando el dueño',
    );
    expect(e.motivo,
        'Cobro repetido el mismo día: lo está revisando el dueño');
    expect(e.accion, contains('La decide el dueño'));
  });
}
