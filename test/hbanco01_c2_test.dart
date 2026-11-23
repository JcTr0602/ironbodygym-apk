/// H-BANCO-01 (c2′, adjudicación del 2026-11-21): los cierres
/// SIN ESCRITURA del servidor no dejan vencimiento fantasma.
///
/// - Caso 1 (gemelo del test especificado en la adjudicación):
///   un pago_mensual offline con parche optimista cierra con el
///   sobre necesita_revision de (c1) → la op queda en revisión,
///   el pagado_hasta vuelve al autoritativo y no queda sello de
///   procedencia residual.
/// - Caso 2: regalar_mes_cumpleanos cierra 'aplicada' con
///   sin_cambios → los +30 optimistas se revierten DESDE EL
///   RESULTADO y la meta anual queda coherente (el año sí
///   quedó regalado, con la fecha verdadera).
/// - Caso 3: pago_mensual sobre cliente Casa cierra 'aplicada'
///   con casa_sin_cargo → el espejo se reconcilia desde el
///   resultado y el cliente queda anotado para el refresco
///   puntual (red de seguridad: el flag Casa vive más allá
///   del vencimiento).
/// - Caso 4: la traducción de «Qué falló» del motivo nuevo.
/// - Caso 5 (guarda): un cierre 'aplicada' NORMAL (el pago sí
///   nació) no toca ni el vencimiento ni el sello.
/// - Caso 6 (guarda): si la procedencia es de OTRA op, la
///   reconciliación no pisa y pide la re-descarga completa.
/// - Caso 7 (Yunque A-1): regalar_dias_premio CON sello
///   cierra con sin_cambios → revierte al autoritativo.
/// - Caso 8 (Yunque A-1, cinturón): sin sello → 'omitido'
///   anota el refresco puntual.
///
/// Ampliación 1.39 (Argón, veredicto del paquete nº 3 —
/// HB01-09, parte de app):
/// - Caso 9 (HB01-04): normalizarFilaResultado con la forma
///   del GET de fallback (aplicada=true + sobre con
///   necesita_revision) NO degrada a 'rechazada'; guardas
///   P-1 intactas (rechazo sin bandera, pausa del candado).
/// - Caso 10 (HB01-04): con el fallback, «Qué falló» conserva
///   la traducción dedicada de H-BANCO-01.
/// - Caso 11 (HB01-08a): el cierre sin-escritura con
///   procedencia 'ajeno' enciende el pull protegido del ciclo.
/// - Caso 12 (HB01-08b): en la rama necesita_revision la
///   reversión del vencimiento precede al markOp terminal
///   (contrato estructural sobre la fuente, precedente de la
///   casa: la ventana de crash no se simula en runtime).
/// (El caso «casa_sin_cargo con pagado_hasta: null» de
/// HB01-09 vive en el carril H-03: test/hbanco01_h03_localdb_
/// test.dart, casos H03-L1/H03-L2 — HB01-05 es su corrección.)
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
  final dbPath = p.join(dir, 'test_hbanco01_c2.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return LocalDb.instance.db;
}

int _seq = 9100;

Future<void> _espejoCliente(
    Database db, int cid, String pagadoHasta) async {
  await db.insert('clientes', {
    'id': cid,
    'data': jsonEncode({
      'id': cid,
      'nombre': 'Cliente HBanco01 $cid',
      'pagado_hasta': pagadoHasta,
    }),
    'sync_seq': _seq++,
  });
}

/// Pinta el optimista como lo hacen el preview de cobro y las
/// pantallas del regalo: espejo + sello de procedencia + op en
/// la cola ya enviada.
Future<void> _pintarOptimista(
  Database db, {
  required String uuid,
  required String tipo,
  required Map<String, dynamic> payload,
  required int cid,
  required String optimista,
}) async {
  await LocalDb.instance.updateMirrorPagadoHasta(cid, optimista);
  await LocalDb.instance.registrarProcedenciaPago(cid, uuid);
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': tipo,
    'payload': jsonEncode(payload),
    'estado': 'enviada',
    'creada_ts': '2026-11-21T10:00:00-04:00',
  });
}

Future<Map<String, dynamic>> _filaCliente(int cid) async {
  final filas = await LocalDb.instance.mirrorPorIds('clientes', [cid]);
  return filas.single;
}

Future<String> _estadoOp(Database db, String uuid) async {
  final ops = await db.query('ops_queue',
      columns: ['estado'], where: 'op_uuid=?', whereArgs: [uuid]);
  return '${ops.single['estado']}';
}

const _motivoC1 =
    'Cobro repetido el mismo día: ya hay un pago igual de este '
    'cliente hoy y no se cobró dos veces; lo está revisando el '
    'dueño';

void main() {
  LocalDb.nombreArchivoDbForzado = 'test_hbanco01_c2.db';

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  test('Caso 1: pago_mensual con el sobre necesita_revision de '
      '(c1) revierte el vencimiento y no deja sello', () async {
    final db = await _abrirDbVacia();
    const cid = 501;
    const uuid = 'hbanco01-caso1';
    await _espejoCliente(db, cid, '2026-11-20');
    await _pintarOptimista(
      db,
      uuid: uuid,
      tipo: 'pago_mensual',
      payload: {
        'cliente_id': cid,
        'monto': 2000,
        'metodo': 'efectivo',
        'periodo': 'mensual',
        'meses': 1,
        'fecha': '2026-11-21',
        'pagado_hasta': '2026-12-20',
        'pagado_hasta_anterior': '2026-11-20',
      },
      cid: cid,
      optimista: '2026-12-20',
    );

    await SyncEngine.instance.barridoConfirmacion(
      verificar: (uuids) async => {
        for (final u in uuids)
          u: (
            estado: 'necesita_revision',
            resultado: {
              'ok': false,
              'error': _motivoC1,
              'necesita_revision': true,
              'resultado': {
                'cliente_id': cid,
                'pagado_hasta': '2026-11-20',
                'monto': 2000.0,
                'duplicado': true,
              },
            },
            error: _motivoC1,
          ),
      },
    );

    expect(await _estadoOp(db, uuid), 'necesita_revision');
    final fila = await _filaCliente(cid);
    expect(fila['pagado_hasta'], '2026-11-20',
        reason: 'el vencimiento vuelve al autoritativo en el acto');
    expect(fila['ultimo_pago_op_uuid'], isNull,
        reason: 'sin sello de procedencia residual de la op muerta');
    final ops = await db.query('ops_queue',
        columns: ['error'], where: 'op_uuid=?', whereArgs: [uuid]);
    expect('${ops.single['error']}', contains('Cobro repetido'),
        reason: 'el motivo de (c1) queda guardado para «Qué falló»');
    await db.close();
  });

  test('Caso 2: regalar_mes_cumpleanos aplicada con sin_cambios '
      'revierte los +30 desde el resultado y la meta queda '
      'coherente', () async {
    final db = await _abrirDbVacia();
    const cid = 502;
    const uuid = 'hbanco01-caso2';
    await _espejoCliente(db, cid, '2026-11-25');
    await _pintarOptimista(
      db,
      uuid: uuid,
      tipo: 'regalar_mes_cumpleanos',
      payload: {'cliente_id': cid, 'fecha': '2026-11-21'},
      cid: cid,
      optimista: '2026-12-25',
    );
    await LocalDb.instance.setMeta(
        'regalo_cumple_${cid}_2026',
        jsonEncode({'anterior': '2026-11-25', 'nuevo': '2026-12-25'}));

    await SyncEngine.instance.barridoConfirmacion(
      verificar: (uuids) async => {
        for (final u in uuids)
          u: (
            estado: 'aplicada',
            resultado: {
              'ok': true,
              'resultado': {
                'sin_cambios': true,
                'motivo': 'regalo_anual_existente',
                'pagado_hasta': '2026-12-20',
              },
            },
            error: null,
          ),
      },
    );

    expect(await _estadoOp(db, uuid), 'aplicada');
    final fila = await _filaCliente(cid);
    expect(fila['pagado_hasta'], '2026-12-20',
        reason: 'el autoritativo del resultado, no el +30 pintado');
    expect(fila['ultimo_pago_op_uuid'], isNull,
        reason: 'el sello nombraba a una op que no escribió nada');
    final metaCruda =
        await LocalDb.instance.getMeta('regalo_cumple_${cid}_2026');
    final meta = jsonDecode(metaCruda!) as Map<String, dynamic>;
    expect(meta['nuevo'], '2026-12-20',
        reason: 'la meta anual conserva el año regalado con la '
            'fecha verdadera');
    expect(meta['anterior'], '2026-11-25');
    await db.close();
  });

  test('Caso 3: pago_mensual aplicada con casa_sin_cargo '
      'reconcilia desde el resultado y anota el refresco '
      'puntual', () async {
    final db = await _abrirDbVacia();
    const cid = 503;
    const uuid = 'hbanco01-caso3';
    await _espejoCliente(db, cid, '2026-11-20');
    await _pintarOptimista(
      db,
      uuid: uuid,
      tipo: 'pago_mensual',
      payload: {
        'cliente_id': cid,
        'monto': 2000,
        'metodo': 'efectivo',
        'periodo': 'mensual',
        'meses': 1,
        'fecha': '2026-11-21',
        'pagado_hasta': '2026-12-20',
        'pagado_hasta_anterior': '2026-11-20',
      },
      cid: cid,
      optimista: '2026-12-20',
    );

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
                'pagado_hasta': '2026-11-20',
              },
            },
            error: null,
          ),
      },
    );

    expect(await _estadoOp(db, uuid), 'aplicada');
    final fila = await _filaCliente(cid);
    expect(fila['pagado_hasta'], '2026-11-20',
        reason: 'Casa no se cobró: el vencimiento pintado se va');
    expect(fila['ultimo_pago_op_uuid'], isNull);
    expect(
        SyncEngine.instance.refrescoSinEscrituraPendientesParaTest,
        contains(cid),
        reason: 'el flag Casa vive más allá del vencimiento: '
            'queda anotado el refresco puntual de fin de ciclo');
    await db.close();
  });

  test('Caso 4: «Qué falló» traduce el motivo de (c1)', () {
    final e = explicacionOp(
        estado: 'necesita_revision', error: _motivoC1);
    expect(e.motivo,
        'Cobro repetido el mismo día: lo está revisando el dueño.');
    expect(e.accion, contains('La decide el dueño'));
  });

  test('Caso 5 (guarda): un cierre aplicada normal no toca el '
      'vencimiento ni el sello', () async {
    final db = await _abrirDbVacia();
    const cid = 504;
    const uuid = 'hbanco01-caso5';
    await _espejoCliente(db, cid, '2026-11-20');
    await _pintarOptimista(
      db,
      uuid: uuid,
      tipo: 'pago_mensual',
      payload: {
        'cliente_id': cid,
        'monto': 2000,
        'metodo': 'efectivo',
        'periodo': 'mensual',
        'meses': 1,
        'fecha': '2026-11-21',
        'pagado_hasta': '2026-12-20',
        'pagado_hasta_anterior': '2026-11-20',
      },
      cid: cid,
      optimista: '2026-12-20',
    );

    await SyncEngine.instance.barridoConfirmacion(
      verificar: (uuids) async => {
        for (final u in uuids)
          u: (
            estado: 'aplicada',
            resultado: {
              'ok': true,
              'resultado': {
                'cliente_id': cid,
                'pagado_hasta': '2026-12-20',
                'monto': 2000.0,
              },
            },
            error: null,
          ),
      },
    );

    expect(await _estadoOp(db, uuid), 'aplicada');
    final fila = await _filaCliente(cid);
    expect(fila['pagado_hasta'], '2026-12-20');
    expect(fila['ultimo_pago_op_uuid'], uuid,
        reason: 'el pago SÍ nació: su sello es correcto y se queda');
    await db.close();
  });

  test('Caso 6 (guarda): procedencia de otra op → no pisa y '
      'pide la re-descarga completa', () async {
    final db = await _abrirDbVacia();
    const cid = 505;
    await _espejoCliente(db, cid, '2026-11-20');
    // Otra op posterior ya pintó su vencimiento y su sello.
    await LocalDb.instance.updateMirrorPagadoHasta(cid, '2027-01-19');
    await LocalDb.instance
        .registrarProcedenciaPago(cid, 'op-posterior');
    final desenlace = await LocalDb.instance
        .reconciliarPagadoHastaSinEscrituraDeOp(
      {
        'op_uuid': 'op-vieja',
        'tipo': 'pago_mensual',
        'payload': jsonEncode({
          'cliente_id': cid,
          'pagado_hasta': '2026-12-20',
          'pagado_hasta_anterior': '2026-11-20',
        }),
      },
      {'duplicado': true, 'pagado_hasta': '2026-11-20'},
    );
    expect(desenlace, 'ajeno');
    final fila = await _filaCliente(cid);
    expect(fila['pagado_hasta'], '2027-01-19',
        reason: 'el vencimiento vigente es de la op posterior');
    expect(fila['ultimo_pago_op_uuid'], 'op-posterior');
    expect(
        await LocalDb.instance.getMeta('forzar_redescarga_clientes'),
        '1');
    await db.close();
  });

  test('Caso 7 (A-1): regalar_dias_premio CON sello aplicada '
      'con sin_cambios revierte al autoritativo', () async {
    final db = await _abrirDbVacia();
    const cid = 506;
    const uuid = 'hbanco01-caso7-premio';
    await _espejoCliente(db, cid, '2026-11-20');
    // Pintura como la hace _aprobarReal TRAS A-1: espejo +
    // sello de procedencia (el payload no trae pagado_hasta:
    // sin sello la guarda era ciega — ese era el hueco).
    await _pintarOptimista(
      db,
      uuid: uuid,
      tipo: 'regalar_dias_premio',
      payload: {
        'cliente_id': cid,
        'vale_id': 77,
        'fecha': '2026-11-21',
      },
      cid: cid,
      optimista: '2026-12-05',
    );

    await SyncEngine.instance.barridoConfirmacion(
      verificar: (uuids) async => {
        for (final u in uuids)
          u: (
            estado: 'aplicada',
            resultado: {
              'ok': true,
              'resultado': {
                'sin_cambios': true,
                'motivo': 'pago_ya_insertado',
                'pagado_hasta': '2026-11-20',
              },
            },
            error: null,
          ),
      },
    );

    expect(await _estadoOp(db, uuid), 'aplicada');
    final fila = await _filaCliente(cid);
    expect(fila['pagado_hasta'], '2026-11-20',
        reason: 'A-1: con sello, esMiPintura es verdadero y el '
            'fantasma +15 del premio se revierte al autoritativo');
    expect(fila['ultimo_pago_op_uuid'], isNull,
        reason: 'el sello de una op sin escritura no sobrevive');
    await db.close();
  });

  test('Caso 8 (A-1 cinturón): regalar_dias_premio SIN sello '
      'con sin_cambios → omitido anota el refresco puntual',
      () async {
    final db = await _abrirDbVacia();
    const cid = 507;
    const uuid = 'hbanco01-caso8-premio-sin-sello';
    await _espejoCliente(db, cid, '2026-11-20');
    // Pintura LEGADA (pre A-1): espejo sin sello y payload
    // sin pagado_hasta → la reconciliación devuelve
    // 'omitido'; el cinturón debe anotar el refresco.
    await LocalDb.instance.updateMirrorPagadoHasta(cid, '2026-12-05');
    await db.insert('ops_queue', {
      'op_uuid': uuid,
      'tipo': 'regalar_dias_premio',
      'payload': jsonEncode({
        'cliente_id': cid,
        'vale_id': 78,
        'fecha': '2026-11-21',
      }),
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
                'sin_cambios': true,
                'motivo': 'pago_ya_insertado',
                'pagado_hasta': '2026-11-20',
              },
            },
            error: null,
          ),
      },
    );

    expect(await _estadoOp(db, uuid), 'aplicada');
    expect(
        SyncEngine.instance.refrescoSinEscrituraPendientesParaTest,
        contains(cid),
        reason: 'A-1 cinturón: omitido con marca sin-escritura '
            'anota el refresco puntual de fin de ciclo');
    await db.close();
  });

  test('Caso 9 (HB01-04): normalizarFilaResultado no degrada '
      'la revisión en el GET de fallback', () {
    // Forma RPC (control): la columna estado ya dice revisión.
    final rpc = normalizarFilaResultado({
      'estado': 'necesita_revision',
      'resultado': {
        'ok': false,
        'error': _motivoC1,
        'necesita_revision': true,
        'resultado': {'duplicado': true},
      },
      'error': _motivoC1,
    });
    expect(rpc.estado, 'necesita_revision');

    // Forma GET de fallback (el hueco de HB01-04): sin columna
    // estado, aplicada=true y el sobre ok=false CON la bandera
    // de revisión — la regla P-1 lo degradaba a 'rechazada'.
    final fallback = normalizarFilaResultado({
      'aplicada': true,
      'resultado': {
        'ok': false,
        'error': _motivoC1,
        'necesita_revision': true,
        'resultado': {'duplicado': true},
      },
    });
    expect(fallback.estado, 'necesita_revision',
        reason: 'la bandera del sobre manda sobre la '
            'degradación P-1: es revisión, no rechazo');

    // Guardas P-1 intactas: el rechazo del puente SIN bandera
    // sigue degradando, y la pausa del candado no es rechazo.
    final rechazo = normalizarFilaResultado({
      'aplicada': true,
      'resultado': {'ok': false, 'error': 'motivo de negocio'},
    });
    expect(rechazo.estado, 'rechazada');
    final pausada = normalizarFilaResultado({
      'aplicada': true,
      'resultado': {'ok': false, 'codigo': 'ACCESO_PAUSADO'},
    });
    expect(pausada.estado, 'aplicada');
    final aplicadaOk = normalizarFilaResultado({
      'aplicada': true,
      'resultado': {
        'ok': true,
        'resultado': {'pagado_hasta': '2026-12-20'},
      },
    });
    expect(aplicadaOk.estado, 'aplicada');
    final enVuelo = normalizarFilaResultado({
      'aplicada': false,
      'resultado': null,
    });
    expect(enVuelo.estado, 'pendiente');
  });

  test('Caso 10 (HB01-04): con el fallback, «Qué falló» '
      'conserva la traducción dedicada de H-BANCO-01', () {
    final rec = normalizarFilaResultado({
      'aplicada': true,
      'resultado': {
        'ok': false,
        'error': _motivoC1,
        'necesita_revision': true,
        'resultado': {'duplicado': true},
      },
    });
    final e = explicacionOp(estado: rec.estado, error: _motivoC1);
    expect(e.motivo,
        'Cobro repetido el mismo día: lo está revisando el dueño.');
    expect(e.accion, contains('La decide el dueño'));
    expect(e.accion, isNot(contains('Puedes reintentarla')),
        reason: 'la acción genérica de rechazo empujaba a '
            'reintentar un cobro que el dueño está revisando');
  });

  test('Caso 11 (HB01-08a): el cierre sin-escritura con '
      'procedencia ajena enciende el pull protegido del ciclo',
      () async {
    final db = await _abrirDbVacia();
    const cid = 508;
    const uuid = 'hbanco01-caso11';
    await _espejoCliente(db, cid, '2026-11-20');
    // La pintura vigente es de OTRA op posterior (como el
    // Caso 6, pero ejercido a través del motor).
    await LocalDb.instance.updateMirrorPagadoHasta(cid, '2027-01-19');
    await LocalDb.instance
        .registrarProcedenciaPago(cid, 'op-posterior');
    await db.insert('ops_queue', {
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
      'estado': 'enviada',
      'creada_ts': '2026-11-21T10:00:00-04:00',
    });
    SyncEngine.instance.limpiarPullProtegidoParaTest();

    await SyncEngine.instance.barridoConfirmacion(
      verificar: (uuids) async => {
        for (final u in uuids)
          u: (
            estado: 'aplicada',
            resultado: {
              'ok': true,
              'resultado': {
                'cliente_id': cid,
                'duplicado': true,
                'pagado_hasta': '2026-11-20',
              },
            },
            error: null,
          ),
      },
    );

    expect(await _estadoOp(db, uuid), 'aplicada');
    expect(
        await LocalDb.instance.getMeta('forzar_redescarga_clientes'),
        '1',
        reason: 'el núcleo pide la re-descarga completa (meta)');
    expect(SyncEngine.instance.pullProtegidoPendienteParaTest,
        isTrue,
        reason: 'HB01-08a: «ajeno» también enciende el pull '
            'protegido de ESTE ciclo, como hace la reversión '
            'del vencimiento ante la misma procedencia');
    final fila = await _filaCliente(cid);
    expect(fila['pagado_hasta'], '2027-01-19',
        reason: 'la pintura de la op posterior no se pisa');
    await db.close();
  });

  test('Caso 12 (HB01-08b): en la rama necesita_revision la '
      'reversión del vencimiento precede al markOp terminal',
      () {
    final src = File('lib/sync.dart').readAsStringSync();
    final inicio =
        src.indexOf("if (rec.estado == 'necesita_revision') {");
    expect(inicio, greaterThanOrEqualTo(0),
        reason: 'la rama de revisión de _aplicarEstadoServidor '
            'debe existir');
    final rama = src.substring(inicio);
    final iMark = rama.indexOf("markOp(uuid, 'necesita_revision'");
    final iRev = rama.indexOf('_revertirVencimientoOptimista(op)');
    expect(iMark, greaterThanOrEqualTo(0));
    expect(iRev, greaterThanOrEqualTo(0));
    expect(iRev, lessThan(iMark),
        reason: 'si el proceso muere entre el markOp y la '
            'reversión, la op ya terminal conserva el '
            'vencimiento fantasma: la reversión va primero '
            '(HB01-08b)');
  });
}
