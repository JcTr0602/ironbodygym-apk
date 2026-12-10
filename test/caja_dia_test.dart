/// P-GES-25 (Gestión 1.48, residuos F-CAJA-2): el cargador
/// único de la Caja del día — movimientos tipados, dedupe
/// por (opUuid, subtipo), totales CONTADOS por método y
/// alcance Del gym/Tuya. Solo se prueba la parte pura
/// (constructores, fusión, totales, alcance): la lectura de
/// BD del cargador se ejercita en el banco.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/caja_dia.dart';

MovimientoCajaDia _mov({
  String uuid = 'u1',
  String subtipo = 'pago',
  TipoMovimientoCajaDia tipo = TipoMovimientoCajaDia.pago,
  String metodo = 'efectivo',
  String moneda = 'CUP',
  double monto = 100,
  int? tid = 111,
  OrigenMovimientoCajaDia origen = OrigenMovimientoCajaDia.cola,
}) =>
    MovimientoCajaDia(
      tipo: tipo,
      subtipo: subtipo,
      opUuid: uuid,
      metodo: metodo,
      moneda: moneda,
      monto: monto,
      fecha: '2026-12-10',
      telegramId: tid,
      clienteId: 5,
      descripcion: 'x',
      origen: origen,
    );

void main() {
  group('P-GES-25 fusión con dedupe (opUuid, subtipo)', () {
    test(
        'el suplemento de una inscripción ni desaparece al '
        'sincronizar ni se duplica', () {
      // La op en cola trae DOS movimientos (pago + suplemento,
      // mismo uuid). El espejo, tras sincronizar, trae las
      // DOS filas con el mismo uuid y subtipos distintos.
      final cola = [
        _mov(uuid: 'op1', subtipo: 'pago', monto: 4000),
        _mov(
            uuid: 'op1',
            subtipo: 'suplemento',
            tipo: TipoMovimientoCajaDia.ventaSuplemento,
            monto: 600),
      ];
      final espejo = [
        _mov(
            uuid: 'op1',
            subtipo: 'pago',
            monto: 4000,
            origen: OrigenMovimientoCajaDia.espejo),
        _mov(
            uuid: 'op1',
            subtipo: 'suplemento',
            tipo: TipoMovimientoCajaDia.ventaSuplemento,
            monto: 600,
            origen: OrigenMovimientoCajaDia.espejo),
      ];
      final fusion = fusionarMovimientosCajaDia(deCola: cola, deEspejo: espejo);
      // Ni 4 (duplicado) ni 1 (el suplemento tragado por la
      // llave solo-uuid): quedan los 2, y manda la foto de
      // la cola (primera aparición).
      expect(fusion.length, 2);
      expect(fusion.every((m) => m.origen == OrigenMovimientoCajaDia.cola),
          isTrue);
      final t = totalesCajaDia(fusion);
      expect(t.efectivoCup, 4600);
    });

    test('sin uuid no se descarta dinero (regla de la llave)', () {
      final fusion = fusionarMovimientosCajaDia(
        deCola: [_mov(uuid: '', monto: 100)],
        deEspejo: [_mov(uuid: '', monto: 100, origen: OrigenMovimientoCajaDia.espejo)],
      );
      expect(fusion.length, 2);
    });
  });

  group('P-GES-25 totales contados, nunca por resta', () {
    test('cada movimiento suma a SU método y SU moneda', () {
      final t = totalesCajaDia([
        _mov(metodo: 'efectivo', moneda: 'CUP', monto: 4000),
        _mov(metodo: 'transferencia', moneda: 'CUP', monto: 5000, subtipo: 'pago'),
        _mov(metodo: 'efectivo', moneda: 'USD', monto: 10, subtipo: 'suplemento'),
        _mov(metodo: 'transferencia', moneda: 'USD', monto: 20, subtipo: 'suplemento'),
      ]);
      expect(t.efectivoCup, 4000);
      expect(t.transferenciaCup, 5000);
      expect(t.efectivoUsd, 10);
      expect(t.transferenciaUsd, 20);
    });
  });

  group('P-GES-25 constructores desde filas y ops', () {
    test('pago del espejo anulado en cola o de Casa no entra', () {
      final fila = <String, dynamic>{
        'id': 9,
        'monto': 4000,
        'metodo': 'efectivo',
        'fecha': '2026-12-10',
        'cliente_id': 5,
        'op_uuid': 'e1',
      };
      expect(
          movimientoPagoEspejoCajaDia(fila,
              anuladosEnCola: {9}, casas: const {}),
          isNull);
      expect(
          movimientoPagoEspejoCajaDia(fila,
              anuladosEnCola: const {}, casas: {5}),
          isNull);
      final ok = movimientoPagoEspejoCajaDia(fila,
          anuladosEnCola: const {}, casas: const {});
      expect(ok, isNotNull);
      expect(ok!.monto, 4000);
      expect(ok.metodo, 'efectivo');
    });

    test(
        'la op inscripcion_venta_suplemento produce pago + '
        'suplemento con el mismo uuid y subtipos distintos', () {
      final movs = movimientosDeOpColaCajaDia(
        {'tipo': 'inscripcion_venta_suplemento', 'op_uuid': 'op9', 'telegram_id': 111},
        {
          'fecha': '2026-12-10',
          'metodo': 'transferencia',
          'cliente_id': 5,
          'venta': {'cantidad': 2, 'precio': 300, 'moneda': 'CUP'},
        },
        montoPago: 5000,
      );
      expect(movs.length, 2);
      final pago = movs.singleWhere((m) => m.subtipo == 'pago');
      final sup = movs.singleWhere((m) => m.subtipo == 'suplemento');
      expect(pago.opUuid, sup.opUuid);
      expect(pago.monto, 5000);
      expect(pago.metodo, 'transferencia');
      // El suplemento se cobra aparte, en efectivo (D-04),
      // aunque la inscripción vaya por transferencia.
      expect(sup.monto, 600);
      expect(sup.metodo, 'efectivo');
    });

    test('venta de servicio del espejo: reverso y Casa fuera', () {
      final base = <String, dynamic>{
        'id': 3,
        'precio_unitario': 600,
        'cantidad': 2,
        'metodo': 'efectivo',
        'fecha': '2026-12-10',
        'registrado_por': 111,
        'op_uuid': 's1',
      };
      expect(
          movimientoServicioEspejoCajaDia({...base, 'reverso_de': 3},
              idsReversadas: const {}),
          isNull);
      expect(
          movimientoServicioEspejoCajaDia(base, idsReversadas: {3}),
          isNull);
      expect(
          movimientoServicioEspejoCajaDia({...base, 'casa': 1},
              idsReversadas: const {}),
          isNull);
      final ok =
          movimientoServicioEspejoCajaDia(base, idsReversadas: const {});
      expect(ok!.monto, 1200);
    });
  });

  group('P-GES-25 alcance Del gym / Tuya', () {
    test('Tuya filtra por responsable; sin identidad, vacío', () {
      final movs = [_mov(tid: 111), _mov(tid: 222, subtipo: 'diario')];
      expect(filtrarAlcanceCajaDia(movs, AlcanceCajaDia.gym, 111).length, 2);
      final tuya = filtrarAlcanceCajaDia(movs, AlcanceCajaDia.tuya, 111);
      expect(tuya.length, 1);
      expect(tuya.single.telegramId, 111);
      expect(filtrarAlcanceCajaDia(movs, AlcanceCajaDia.tuya, null), isEmpty);
    });
  });
}
