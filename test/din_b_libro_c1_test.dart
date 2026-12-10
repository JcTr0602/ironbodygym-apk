/// 1.48 · Familia DIN-B (adjudicación ADJ_DIN_B): el motor Dart
/// del libro C1 y la muerte de ops de entrega.
///
/// - DIN-B-01: `supMarcados` de contribucionLibroC1 aplica las
///   guardas de anulada/transferencia que ya aplican las bases.
/// - DIN-B-02: idsCubiertosLibroC1 excluye los ids de la fila
///   local viva cuando el espejo trae ese uuid en forma anulada.
/// - DIN-B-04: parsers de ids tolerantes (enteroTolerante) y
///   fecha FIFO con parseParedHabana.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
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

Future<void> _limpiar(Database db) async {
  for (final t in [
    'pagos',
    'pagos_diarios',
    'ventas_suplementos',
    'servicio_ventas',
    'ops_queue',
    'liquidaciones_caja',
    'entregas_efectivo',
    'espejo_entregas_efectivo',
    'espejo_entregas_efectivo_usd',
  ]) {
    try {
      await db.delete(t);
    } catch (_) {}
  }
}

Future<void> _venta(Database db, int id, Map<String, dynamic> data) =>
    db.insert('ventas_suplementos', {
      'id': id,
      'data': jsonEncode({'id': id, ...data}),
      'sync_seq': 900 + id,
    });

Future<void> _espejoEntrega(
  Database db, {
  required int id,
  required String opUuid,
  required String? opIdsJson,
  required double? resto,
  required double monto,
}) async {
  await db.insert('espejo_entregas_efectivo', {
    'id': id,
    'data': jsonEncode({
      'id': id,
      'op_uuid': opUuid,
      'entrenador_telegram_id': _tid,
      'monto_entregado': monto,
      'fecha_habana': '2026-11-19',
      'autor_dueno_id': 735772141,
      'movimiento': 'entrega_efectivo_dueno',
      'creada_ts': '2026-11-19T10:00:00',
      'op_ids_json': opIdsJson,
      'resto_sin_ids': resto,
    }),
    'sync_seq': id,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DIN-B-01 · supMarcados con guarda de anulada/transferencia',
      () {
    late Database db;
    setUp(() async {
      db = await _abrirDbVacia();
      await _limpiar(db);
    });

    test(
        'una venta anulada o por transferencia cubierta por una '
        'recogida NO resta del pendiente; la viva sí', () async {
      // Venta anulada marcada en el espejo (el camino defensivo
      // de corr139-dinero): pendiente en la base ya la excluye.
      await _venta(db, 10, {
        'registrado_por': _tid,
        'entregado': 0,
        'total': 1000,
        'moneda': 'CUP',
        'metodo': 'efectivo',
        'anulada': 1,
        'fecha': '2026-11-18',
      });
      // Venta por transferencia: ese dinero nunca estuvo en la
      // gaveta del entrenador.
      await _venta(db, 11, {
        'registrado_por': _tid,
        'entregado': 0,
        'total': 500,
        'moneda': 'CUP',
        'metodo': 'transferencia',
        'fecha': '2026-11-18',
      });
      // Venta viva en efectivo: la única que el libro debe restar.
      await _venta(db, 12, {
        'registrado_por': _tid,
        'entregado': 0,
        'total': 700,
        'moneda': 'CUP',
        'metodo': 'efectivo',
        'fecha': '2026-11-18',
      });
      await _espejoEntrega(db,
          id: 1,
          opUuid: 'ent-b01',
          opIdsJson: jsonEncode({
            'ventas_suplementos': [10, 11, 12]
          }),
          resto: 0,
          monto: 2200);
      // Sin la guarda, la contribución era 2200 (doble descuento
      // de la anulada y de la transferencia). Con la guarda solo
      // resta la venta viva: 700.
      expect(await contribucionLibroC1(_tid), 700);
    });
  });

  group('DIN-B-02 · anulación que llega solo por espejo', () {
    late Database db;
    setUp(() async {
      db = await _abrirDbVacia();
      await _limpiar(db);
    });

    Future<void> sembrarLocalViva() async {
      await db.insert('entregas_efectivo', {
        'op_uuid': 'ent-b02',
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

    test('sin espejo anulado, la fila local viva sí cubre',
        () async {
      await sembrarLocalViva();
      final cubiertos = await idsCubiertosLibroC1(_tid);
      expect(cubiertos, contains('pagos:501'));
    });

    test(
        'con el espejo en forma anulada, la fila local viva deja '
        'de cubrir y el pago vuelve al FIFO', () async {
      await sembrarLocalViva();
      // La anulación se aplicó en el servidor (otro teléfono):
      // el espejo baja la forma anulada exacta (monto vivo,
      // resto 0, las 4 listas vacías).
      await _espejoEntrega(db,
          id: 2,
          opUuid: 'ent-b02',
          opIdsJson: jsonEncode({
            'pagos': [],
            'pagos_diarios': [],
            'ventas_suplementos': [],
            'servicio_ventas': [],
          }),
          resto: 0,
          monto: 2000);
      final cubiertos = await idsCubiertosLibroC1(_tid);
      expect(cubiertos, isNot(contains('pagos:501')),
          reason: 'el espejo anulado gana sobre la fila local '
              'viva, igual que en contribucionLibroC1');
      // Y el consumidor real: el pago restaurado vuelve a ser
      // seleccionable para componer una nueva recogida.
      await db.insert('pagos', {
        'id': 501,
        'data': jsonEncode({
          'id': 501,
          'monto': 2000,
          'metodo': 'efectivo',
          'entregado': 0,
          'fecha': '2026-11-18',
          'telegram_user_id': _tid,
        }),
        'sync_seq': 501,
        'fecha': '2026-11-18',
        'cliente_id': 7,
        'telegram_user_id': _tid,
        'metodo': 'efectivo',
      });
      final filas = await filasPendientesCupFifo(_tid);
      expect(filas.map((f) => '${f.tabla}:${f.id}'),
          contains('pagos:501'));
    });
  });

  group('DIN-B-04 · ids tolerantes y fecha FIFO de la casa', () {
    late Database db;
    setUp(() async {
      db = await _abrirDbVacia();
      await _limpiar(db);
    });

    test(
        'idsDeFilaEntregaC1 acepta ids en texto y en double, y '
        'descarta solo el ilegible', () {
      final ids = idsDeFilaEntregaC1({
        'op_ids_json': jsonEncode({
          'pagos': ['501', 502.0, 'basura', null],
          'pagos_diarios': [],
          'ventas_suplementos': [],
          'servicio_ventas': [],
        }),
      });
      expect(ids, isNotNull);
      expect(ids!['pagos'], [501, 502]);
    });

    test(
        'idsCubiertosLibroC1 no aborta la fila entera ante un id '
        'en texto', () async {
      await db.insert('entregas_efectivo', {
        'op_uuid': 'ent-b04',
        'entrenador_telegram_id': _tid,
        'monto_entregado': 2000,
        'fecha_habana': '2026-11-19',
        'autor_dueno_id': 735772141,
        'creada_ts': '2026-11-19T10:00:00',
        'op_ids_json': jsonEncode({
          'pagos': ['501', 502],
          'pagos_diarios': [],
          'ventas_suplementos': [],
          'servicio_ventas': [],
        }),
        'resto_sin_ids': 0,
      });
      final cubiertos = await idsCubiertosLibroC1(_tid);
      expect(cubiertos, containsAll(['pagos:501', 'pagos:502']),
          reason: 'con el cast anterior, el id en texto abortaba '
              'la fila y no se cubría ni el id numérico');
    });

    test(
        'contribucionLibroC1 no se rompe ante un id en texto en '
        'el libro', () async {
      await db.insert('pagos', {
        'id': 501,
        'data': jsonEncode({
          'id': 501,
          'monto': 2000,
          'metodo': 'efectivo',
          'entregado': 0,
          'fecha': '2026-11-18',
          'telegram_user_id': _tid,
        }),
        'sync_seq': 501,
        'fecha': '2026-11-18',
        'cliente_id': 7,
        'telegram_user_id': _tid,
        'metodo': 'efectivo',
      });
      await _espejoEntrega(db,
          id: 4,
          opUuid: 'ent-b04-c',
          opIdsJson: jsonEncode({
            'pagos': ['501'],
            'pagos_diarios': [],
            'ventas_suplementos': [],
            'servicio_ventas': [],
          }),
          resto: 0,
          monto: 2000);
      expect(await contribucionLibroC1(_tid), 2000);
    });

    test(
        'el FIFO ordena con parseParedHabana: un sello con Z se '
        'convierte a pared y el ingenuo se conserva tal cual',
        () async {
      Future<void> pago(int id, String fecha) async {
        await db.insert('pagos', {
          'id': id,
          'data': jsonEncode({
            'id': id,
            'monto': 100,
            'metodo': 'efectivo',
            'entregado': 0,
            'fecha': fecha,
            'telegram_user_id': _tid,
          }),
          'sync_seq': id,
          'fecha': fecha,
          'cliente_id': 7,
          'telegram_user_id': _tid,
          'metodo': 'efectivo',
        });
      }

      // Ingenuo 10:00 (ya es pared habanera) y 12:00Z (= 07:00
      // de pared en noviembre, UTC-5): el de la Z es MÁS VIEJO
      // y debe salir primero, sea cual sea la zona del
      // dispositivo que corre el test.
      await pago(601, '2026-11-18T10:00:00');
      await pago(602, '2026-11-18T12:00:00Z');
      final filas = await filasPendientesCupFifo(_tid);
      expect(filas.map((f) => f.id).toList(), [602, 601]);
    });
  });
}
