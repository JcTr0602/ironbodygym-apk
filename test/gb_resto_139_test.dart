/// 1.39 · Caza G-B (resto) — tests de COMPORTAMIENTO:
///
/// - G-B-04: `totalesDiariosUltimos` suma espejo + cola
///   (el mismo overlay que diariosDeHoy/resumen mensual),
///   sin duplicar el diario que ya bajó al espejo.
/// - G-B-08: el método del estimado de Listas se deriva de
///   qué monto trae la tarifa especial (no existe clave
///   `metodo` en la fila): una especial solo-transferencia
///   de 1500 se estima en 1500, no en el estándar en
///   efectivo (2000).
/// - G-B-09: los lectores de «op más antigua»
///   (`isoOpPendienteMasAntigua` y
///   `creadaTsOpPendienteMasVieja`) eligen por época, no
///   por texto: en la hora repetida del cambio de hora
///   (01:30 −04:00 = 05:30Z es ANTES que 01:15 −05:00 =
///   06:15Z, aunque el texto ordene al revés) la más
///   antigua es la de −04:00.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/precio_cobro.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/listas.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

Future<void> _limpiar() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  await db.delete('ops_queue');
  await db.delete('pagos_diarios');
}

Future<void> _opDirecta(String uuid, String creadaTs) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'pago_mensual',
    'payload': '{}',
    'estado': 'pendiente',
    'creada_ts': creadaTs,
  });
}

void main() {
  setUp(_limpiar);

  group('G-B-04 · totalesDiariosUltimos con overlay de cola', () {
    test('espejo + pendiente de hoy suman en la barra de hoy',
        () async {
      final hoy = hoyHabanaIso();
      // Espejo: un diario confirmado de hoy por 200.
      await LocalDb.instance.upsertMirror('pagos_diarios', 1, {
        'id': 1,
        'fecha': hoy,
        'turno': 'mañana',
        'cantidad': 1,
        'total': 200,
        'registrado_por': 1403501391,
        'hora': '08:00',
      }, 10);
      // Cola: otro diario de hoy aún sin sincronizar (2 × 200).
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'pago_diario',
        payload: {
          'fecha': hoy,
          'turno': 'tarde',
          'cantidad': 2,
          'registrado_por': 1403501391,
          'creado_en': '${hoy}T09:00:00',
        },
      );
      final res = await totalesDiariosUltimos(7);
      expect(res.length, 7);
      expect(res.last['fecha'], hoy);
      expect(res.last['total'], 600.0,
          reason: 'espejo 200 + cola 400: la serie de 7 días '
              'debe coincidir con el total del día con overlay');
    });

    test('el pendiente que ya bajó al espejo no se duplica',
        () async {
      final hoy = hoyHabanaIso();
      await LocalDb.instance.upsertMirror('pagos_diarios', 1, {
        'id': 1,
        'fecha': hoy,
        'turno': 'mañana',
        'cantidad': 1,
        'total': 200,
        'registrado_por': 1403501391,
        'creado_en': '${hoy}T08:00:00',
      }, 10);
      // La misma clave de negocio (fecha+hora+turno+cantidad+
      // registrado_por) sigue en cola como 'enviada'.
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'pago_diario',
        payload: {
          'fecha': hoy,
          'turno': 'mañana',
          'cantidad': 1,
          'registrado_por': 1403501391,
          'creado_en': '${hoy}T08:00:00',
        },
      );
      final res = await totalesDiariosUltimos(7);
      expect(res.last['total'], 200.0,
          reason: 'la deduplicación del overlay es por clave '
              'de negocio contra el espejo');
    });

    test('sin cola, la serie es solo el espejo (regresión)',
        () async {
      final hoy = hoyHabanaIso();
      await LocalDb.instance.upsertMirror('pagos_diarios', 1, {
        'id': 1,
        'fecha': hoy,
        'turno': 'mañana',
        'cantidad': 3,
        'total': 600,
        'registrado_por': 1403501391,
      }, 10);
      final res = await totalesDiariosUltimos(7);
      expect(res.last['total'], 600.0);
      expect(res.first['total'], 0.0);
    });
  });

  group('G-B-08 · método del estimado derivado de la especial',
      () {
    const precios = <String, double>{
      'mensual': 2000,
      'transfer': 2500,
      'semanal': 600,
      'quincenal': 1200,
      'menores': 1500,
    };
    final cliente = <String, dynamic>{'id': 999, 'nombre': 'X'};

    double estimado(Map<String, dynamic>? especial) =>
        precioCobroConEspecial(
          cliente: cliente,
          periodo: 'mensual',
          metodo: metodoEstimadoDeEspecial(especial),
          precios: precios,
          especial: especial,
        ).monto;

    test('solo-transferencia 1500 se estima en 1500', () {
      final especial = <String, dynamic>{
        'periodo': 'mensual',
        'monto_efectivo': null,
        'monto_transferencia': 1500.0,
      };
      expect(metodoEstimadoDeEspecial(especial), 'transferencia');
      expect(estimado(especial), 1500.0,
          reason: 'antes caía al estándar en efectivo (2000) '
              'porque leía una clave metodo inexistente');
    });

    test('solo-efectivo 1000 se estima en 1000', () {
      final especial = <String, dynamic>{
        'periodo': 'mensual',
        'monto_efectivo': 1000.0,
        'monto_transferencia': null,
      };
      expect(metodoEstimadoDeEspecial(especial), 'efectivo');
      expect(estimado(especial), 1000.0);
    });

    test('sin especial rige la convención: efectivo estándar',
        () {
      expect(metodoEstimadoDeEspecial(null), 'efectivo');
      expect(estimado(null), 2000.0);
    });

    test('con ambos montos manda efectivo (convención)', () {
      final especial = <String, dynamic>{
        'periodo': 'mensual',
        'monto_efectivo': 1800.0,
        'monto_transferencia': 1500.0,
      };
      expect(metodoEstimadoDeEspecial(especial), 'efectivo');
      expect(estimado(especial), 1800.0);
    });
  });

  group('G-B-09 · op más antigua por época (hora repetida)',
      () {
    // 1-nov, cambio de hora: A 01:30 −04:00 = 05:30Z (más
    // vieja); B 01:15 −05:00 = 06:15Z (más joven). El orden
    // lexicográfico elige B; el de época elige A.
    const a = '2026-11-01T01:30:00-04:00';
    const b = '2026-11-01T01:15:00-05:00';

    test('isoOpPendienteMasAntigua devuelve la de −04:00',
        () async {
      await _opDirecta('op-b-joven', b);
      await _opDirecta('op-a-vieja', a);
      expect(await LocalDb.instance.isoOpPendienteMasAntigua(), a);
    });

    test('creadaTsOpPendienteMasVieja devuelve la de −04:00',
        () async {
      await _opDirecta('op-b-joven', b);
      await _opDirecta('op-a-vieja', a);
      final ts =
          await LocalDb.instance.creadaTsOpPendienteMasVieja();
      expect(ts, DateTime.parse(a));
    });

    test('sin hora repetida, el orden normal no cambia',
        () async {
      await _opDirecta('op-1', '2026-10-20T09:38:00-04:00');
      await _opDirecta('op-2', '2026-10-23T09:38:00-04:00');
      expect(await LocalDb.instance.isoOpPendienteMasAntigua(),
          '2026-10-20T09:38:00-04:00');
    });
  });
}
