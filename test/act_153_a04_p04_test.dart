/// ACT-153 A-04 + P-04 (auditoría §3/§6 · diseño §2.4):
/// A-04 — el «pagado hasta» de un cobro se desambigua por
/// IDENTIDAD del pago: dos pagos el mismo día con
/// vencimientos distintos y sin identidad → null (no se
/// certifica lo ajeno); el resultante de otro día ya no se
/// hereda. P-04 — la fila de un cobro publicado lo pinta
/// como primer segmento de L3, resuelto en la carga; la op
/// en cola nunca lo recibe.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/actividad.dart';
import 'package:ironbody_gym/ui/tarjetas_wa.dart';

import 'jornada_ayudas.dart';

void main() {
  group('ACT-153 A-04 · pagadoHastaDeAquelCobro endurecida', () {
    test('dos pagos el mismo día, distintos vencimientos, '
        'sin identidad: null', () {
      final r = pagadoHastaDeAquelCobro(
        pagosCliente: [
          {'fecha': '2026-03-05', 'pagado_hasta': '2026-04-05'},
          {'fecha': '2026-03-05', 'pagado_hasta': '2026-05-05'},
        ],
        fechaCobroIso: '2026-03-05T09:00:00',
        pagadoHastaActual: '2026-05-05',
      );
      expect(r, isNull,
          reason: 'sin identidad no se sabe cuál dejó este '
              'cobro: no se certifica el de otro pago');
    });

    test('con identidad: manda el pago que casa por op_uuid',
        () {
      final r = pagadoHastaDeAquelCobro(
        pagosCliente: [
          {
            'fecha': '2026-03-05',
            'pagado_hasta': '2026-04-05',
            'op_uuid': 'op-primero',
          },
          {
            'fecha': '2026-03-05',
            'pagado_hasta': '2026-05-05',
            'op_uuid': 'op-segundo',
          },
        ],
        fechaCobroIso: '2026-03-05T09:00:00',
        pagadoHastaActual: '2026-05-05',
        opUuidCobro: 'op-primero',
      );
      expect(r, '2026-04-05');
    });

    test('dos pagos el mismo día con el MISMO vencimiento: '
        'no hay ambigüedad', () {
      final r = pagadoHastaDeAquelCobro(
        pagosCliente: [
          {'fecha': '2026-03-05', 'pagado_hasta': '2026-04-05'},
          {'fecha': '2026-03-05', 'pagado_hasta': '2026-04-05'},
        ],
        fechaCobroIso: '2026-03-05T09:00:00',
        pagadoHastaActual: '2026-04-05',
      );
      expect(r, '2026-04-05');
    });

    test('el resultante de OTRO día ya no se hereda: manda '
        'el vigente si fue el último cobro', () {
      final r = pagadoHastaDeAquelCobro(
        pagosCliente: [
          {'fecha': '2026-03-05', 'pagado_hasta': '2026-04-05'},
        ],
        fechaCobroIso: '2026-03-20T09:00:00',
        pagadoHastaActual: '2026-06-01',
      );
      expect(r, '2026-06-01',
          reason: 'el cobro del 20 no dejó el vencimiento '
              'del pago del 5: dejó el vigente');
    });

    test('identidad sin resultante y con posteriores: null',
        () {
      final r = pagadoHastaDeAquelCobro(
        pagosCliente: [
          {'fecha': '2026-03-05', 'op_uuid': 'op-x'},
          {'fecha': '2026-04-05', 'pagado_hasta': '2026-05-05'},
        ],
        fechaCobroIso: '2026-03-05T09:00:00',
        pagadoHastaActual: '2026-05-05',
        opUuidCobro: 'op-x',
      );
      expect(r, isNull);
    });
  });

  group('ACT-153 P-04 · guarda y segmento (puros)', () {
    test('derivaPagadoHastaActividad: quién sí y quién no', () {
      expect(
          derivaPagadoHastaActividad({
            'accion': 'pago_mensualidad',
            'detalle': 'X — 4000 CUP (mensual, efectivo)',
          }),
          isTrue);
      expect(
          derivaPagadoHastaActividad({
            'accion': 'inscripcion_venta_suplemento',
            'detalle': 'X',
          }),
          isTrue,
          reason: 'la inscripción+venta SÍ deriva (M-1)');
      final no = <String, Map<String, dynamic>>{
        'en cola': {
          'accion': 'pago_mensualidad',
          '_en_cola': true,
          'detalle': 'X',
        },
        'fiado': {
          'accion': 'pago_mensualidad',
          'es_fiado': 1,
          'detalle': 'X',
        },
        'diario': {'accion': 'pago_diario', 'detalle': 'X'},
        'venta suelta': {'accion': 'venta_suplemento', 'detalle': 'X'},
        'saldar': {
          'accion': 'saldar_fiado_suplemento',
          'detalle': 'X',
        },
        'anulación': {'accion': 'anular_pago', 'detalle': 'X'},
        'mes gratis': {
          'accion': 'pago_mensualidad',
          'detalle': 'X (promo: mes gratis)',
        },
        'gasto': {'accion': 'gasto', 'detalle': 'X'},
      };
      no.forEach((nombre, a) {
        expect(derivaPagadoHastaActividad(a), isFalse, reason: nombre);
      });
    });

    test('segmentoPagadoHastaActividad: texto exacto', () {
      expect(segmentoPagadoHastaActividad('2026-01-12', 2026),
          'Pagado hasta 12 ene');
      expect(segmentoPagadoHastaActividad('2027-01-12', 2026),
          'Pagado hasta 12 ene 2027');
      expect(segmentoPagadoHastaActividad('', 2026), '');
      expect(segmentoPagadoHastaActividad('no-fecha', 2026), '');
    });
  });

  group('ACT-153 P-04 · la fila en pantalla', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    setUpAll(() async {
      await jornadaSetUpAll();
      await jornadaCargarRoboto();
    });

    testWidgets('cobro publicado: L3 abre con el pagado hasta',
        (tester) async {
      final hoy = hoyHabanaIso();
      final anio = int.parse(hoy.substring(0, 4));
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await tester.runAsync(() async {
        await LocalDb.instance.upsertMirror('clientes', 7, {
          'id': 7,
          'nombre': 'Cliente Siete',
          'estado': 'activo',
          'pagado_hasta': '${anio + 1}-01-12',
        }, 1);
        await LocalDb.instance.upsertMirror('pagos', 900, {
          'id': 900,
          'cliente_id': 7,
          'fecha': hoy,
          'pagado_hasta': '${anio + 1}-01-12',
          'monto': 4000,
        }, 1);
        await LocalDb.instance.setMeta(
            'sync_estado_actividad',
            jsonEncode([
              {
                'ts': '${hoy}T09:00:00-05:00',
                'captura_ts': '${hoy}T09:00:00-05:00',
                'actor': 'Duany',
                'rol': '',
                'accion': 'pago_mensualidad',
                'detalle':
                    'Cliente Siete — 4000 CUP (mensual, efectivo)',
                'cliente_id': 7,
                'monto_cup': 4000.0,
              },
            ]));
      });
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      await jornadaEsperar(
          tester, find.textContaining('Pagado hasta 12 ene ${anio + 1}'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('op en cola: NO recibe pagado hasta',
        (tester) async {
      final hoy = hoyHabanaIso();
      final anio = int.parse(hoy.substring(0, 4));
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await tester.runAsync(() async {
        await LocalDb.instance.upsertMirror('clientes', 7, {
          'id': 7,
          'nombre': 'Cliente Siete',
          'estado': 'activo',
          'pagado_hasta': '${anio + 1}-01-12',
        }, 1);
        await LocalDb.instance.upsertMirror('pagos', 900, {
          'id': 900,
          'cliente_id': 7,
          'fecha': hoy,
          'pagado_hasta': '${anio + 1}-01-12',
          'monto': 4000,
        }, 1);
        await LocalDb.instance
            .setMeta('sync_estado_actividad', jsonEncode([]));
        final db = await LocalDb.instance.db;
        await db.insert('ops_queue', {
          'op_uuid': 'op-cola-p04',
          'tipo': 'pago_mensual',
          'payload': jsonEncode({
            'cliente_id': 7,
            'periodo': 'mensual',
            'metodo': 'efectivo',
            'monto': 4000,
          }),
          'estado': 'pendiente',
          'creada_ts': '${hoy}T10:00:00-05:00',
          'telegram_id': 735772141,
        });
      });
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      await jornadaEsperar(tester, find.text('Pendiente de subir'));
      expect(find.textContaining('Pagado hasta'), findsNothing,
          reason: 'derivar para la cola daría el vencimiento '
              'del pago ANTERIOR: mentira');
      expect(tester.takeException(), isNull);
    });
  });
}
