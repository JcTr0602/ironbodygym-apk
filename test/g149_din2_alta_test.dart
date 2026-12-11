/// Gestión 1.49 · Oleada 2 ALTA-DIN2: comprobaciones de las
/// piezas de dinero construidas en esta oleada. Cada test
/// reproduce el escenario de campo de su fila adjudicada
/// (antes/después).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/caja_dia.dart';
import 'package:ironbody_gym/diferencias_caja.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tarifa_especial.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/historial_caja.dart';
import 'package:ironbody_gym/ui/pendiente.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _preparar() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  await LocalDb.resetParaTest();
  for (final sufijo in ['', '-wal', '-shm']) {
    try {
      await File('$dbPath$sufijo').delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DIN2-5-12 · overlay de tarifas con guarda de frescura',
      () {
    test('la fila fusionada MÁS NUEVA que la op manda: la op '
        'vieja no impone sus montos', () {
      // Campo: especial otorgada offline a 1000; el dueño la
      // sube a 1800 en otro teléfono y sincroniza — la fusión
      // trae 1800 con ts posterior a la creación de la op.
      final fusionadas = [
        {
          'id': 't1',
          'cliente_id': 70,
          'monto_efectivo': 1800.0,
          'activa': 1,
          'actualizada_ts': '2026-12-10T12:00:00-05:00',
        },
      ];
      final ops = [
        {
          'tipo': 'upsert_tarifa_especial',
          'creada_ts': '2026-12-10T09:00:00-05:00',
          'payload': jsonEncode({
            'id': 't1',
            'cliente_id': 70,
            'monto_efectivo': 1000.0,
            'activa': 1,
          }),
        },
      ];
      final res = aplicarOpsPendientesTarifas(fusionadas, ops);
      expect(res.single['monto_efectivo'], 1800.0);
    });

    test('la op MÁS NUEVA que la fusión sí impone (camino '
        'normal offline)', () {
      final fusionadas = [
        {
          'id': 't1',
          'cliente_id': 70,
          'monto_efectivo': 1800.0,
          'activa': 1,
          'actualizada_ts': '2026-12-10T08:00:00-05:00',
        },
      ];
      final ops = [
        {
          'tipo': 'upsert_tarifa_especial',
          'creada_ts': '2026-12-10T09:00:00-05:00',
          'payload': jsonEncode({
            'id': 't1',
            'cliente_id': 70,
            'monto_efectivo': 1000.0,
            'activa': 1,
          }),
        },
      ];
      final res = aplicarOpsPendientesTarifas(fusionadas, ops);
      expect(res.single['monto_efectivo'], 1000.0);
    });

    test('un revoke viejo no inactiva la fila re-otorgada en '
        'otro teléfono', () {
      final fusionadas = [
        {
          'id': 't1',
          'cliente_id': 70,
          'monto_efectivo': 1800.0,
          'activa': 1,
          'actualizada_ts': '2026-12-10T12:00:00-05:00',
        },
      ];
      final ops = [
        {
          'tipo': 'revoke_tarifa_especial',
          'creada_ts': '2026-12-10T09:00:00-05:00',
          'payload': jsonEncode({'id': 't1', 'activa': 0}),
        },
      ];
      final res = aplicarOpsPendientesTarifas(fusionadas, ops);
      expect(res.single['activa'], 1);
    });
  });

  group('DIN2-3-06 · valoración de la cola alineada con el '
      'espejo', () {
    Map<String, dynamic> op(String tipo) => {
          'tipo': tipo,
          'op_uuid': 'op-x',
          'telegram_id': 111,
          'creada_ts': '2026-12-10T10:00:00-05:00',
        };

    test('venta_servicio sin cantidad ya no vale precio×1: '
        'sin movimiento (el espejo leía cantidad 0)', () {
      final movs = movimientosDeOpColaCajaDia(
        op('venta_servicio'),
        {'fecha': '2026-12-10', 'precio_unitario': 500},
        montoPago: 0,
      );
      expect(movs, isEmpty);
    });

    test('venta_servicio con solo «precio» (sin '
        'precio_unitario) no se valora: el espejo tampoco lo '
        'conoce', () {
      final movs = movimientosDeOpColaCajaDia(
        op('venta_servicio'),
        {'fecha': '2026-12-10', 'precio': 500, 'cantidad': 2},
        montoPago: 0,
      );
      expect(movs, isEmpty);
    });

    test('venta_servicio: la gaveta es del responsable del '
        'payload, no del autor de la op', () {
      final movs = movimientosDeOpColaCajaDia(
        op('venta_servicio'),
        {
          'fecha': '2026-12-10',
          'precio_unitario': 500,
          'cantidad': 2,
          'responsable_efectivo_id': 222,
        },
        montoPago: 0,
      );
      expect(movs, hasLength(1));
      expect(movs.single.monto, 1000);
      expect(movs.single.telegramId, 222);
    });

    test('pago_diario con solo «monto» (sin total) no se '
        'valora: el productor y el espejo solo conocen total',
        () {
      final movs = movimientosDeOpColaCajaDia(
        op('pago_diario'),
        {'fecha': '2026-12-10', 'monto': 300},
        montoPago: 0,
      );
      expect(movs, isEmpty);
      final conTotal = movimientosDeOpColaCajaDia(
        op('pago_diario'),
        {'fecha': '2026-12-10', 'total': 300},
        montoPago: 0,
      );
      expect(conTotal, hasLength(1));
      expect(conTotal.single.monto, 300);
    });
  });

  group('DIN2-3-07 · anulaciones/reversos en cola fuera de la '
      'foto del espejo', () {
    test('venta de suplemento con anulación viva en cola no '
        'produce movimiento', () {
      final v = <String, dynamic>{
        'id': 7,
        'cantidad': 1,
        'precio': 1500,
        'moneda': 'CUP',
        'metodo': 'efectivo',
        'fecha': '2026-12-10',
        'registrado_por': 111,
        'op_uuid': 'v7',
      };
      expect(movimientoVentaSuplementoEspejoCajaDia(v), isNotNull);
      expect(
          movimientoVentaSuplementoEspejoCajaDia(v,
              anuladasEnCola: {7}),
          isNull);
    });
  });

  group('DIN2-3-08 · historial: reversada y reverso fuera '
      'ambos', () {
    test('el caso −1.500: reverso sin responsable ya no deja '
        'la original sumando', () {
      const gabriel = 1403501391;
      final cierres = [
        {'fecha': '2026-10-30', 'turno': 'manana', 'telegram_id': gabriel},
      ];
      final keys = clavesDeCierres(cierres);
      final res = agruparCobradosPorFranja(
        paresDia: keys.paresDia,
        claves: keys.claves,
        primerTurno: keys.primerTurno,
        pagos: const [],
        diarios: const [],
        ventasCup: const [],
        ventasUsd: const [],
        ventasServicio: [
          {
            'id': 7,
            'casa': 0,
            'metodo': 'efectivo',
            'fecha': '2026-10-30',
            'hora': '09:00',
            'responsable_efectivo_id': gabriel,
            'registrado_por': gabriel,
            'precio_unitario': 1500,
            'cantidad': 1,
          },
          {
            'id': 8,
            'casa': 0,
            'metodo': 'efectivo',
            'fecha': '2026-10-30',
            'hora': '10:00',
            'responsable_efectivo_id': null,
            'registrado_por': 735772141,
            'reverso_de': 7,
            'precio_unitario': 1500,
            'cantidad': -1,
          },
          // Una venta normal del mismo turno sí cuenta.
          {
            'id': 9,
            'casa': 0,
            'metodo': 'efectivo',
            'fecha': '2026-10-30',
            'hora': '11:00',
            'responsable_efectivo_id': gabriel,
            'registrado_por': gabriel,
            'precio_unitario': 900,
            'cantidad': 1,
          },
        ],
      );
      // Solo la venta normal: ni +1.500 de la reversada ni el
      // reverso huérfano.
      expect(res.cup['2026-10-30|manana|$gabriel'], 900.0);
    });
  });

  group('DIN2-2-05 · neto de la tarjeta tras liquidar con '
      'arrastre', () {
    test('el residual real queda visible: con las patas '
        'consumidas en cero, el neto es el arrastre', () {
      // Campo verificado de la fila: listado 10.000 −
      // adelantos 2.000 − C1 1.000 = esperado 7.000;
      // entregados 4.000 → arrastre 3.000. ANTES el optimista
      // dejaba adelantos y C1 intactos y el neto pintaba
      // 0 + 3.000 − 2.000 − 1.000 = 0 (cobrado). DESPUÉS las
      // patas quedan consumidas (0) y el neto es 3.000.
      expect(
          netoPendienteEntrenador(
              listado: 0,
              arrastre: 3000,
              contribucion: 0,
              exceso: 0,
              adelantos: 0),
          3000);
      // La fórmula con las patas SIN consumir reproduce el
      // cero falso de antes (documenta el defecto).
      expect(
          netoPendienteEntrenador(
              listado: 0,
              arrastre: 3000,
              contribucion: 1000,
              exceso: 0,
              adelantos: 2000),
          0);
    });
  });

  group('DIN2-1-13 · expediente provisional con sus datos',
      () {
    test('abrir offline: la bandeja suma el monto y el '
        'entrenador lo ve', () async {
      await _preparar();
      await LocalDb.instance.upsertMirrorTexto(
          'liquidaciones_caja',
          'liq-d2',
          {
            'id': 'liq-d2',
            'entrenador_telegram_id': 111,
            'entrenador_nombre': 'Gabriel',
            'moneda': 'CUP',
            'monto_esperado': 2000,
            'monto_entregado': 1500,
            'saldo_arrastre': 0,
            'creada_en': '2026-12-10T09:00:00-05:00',
          },
          1);
      await DiferenciasCajaService.instance
          .abrir(liquidacionId: 'liq-d2', explicacion: 'faltó');
      final svc = DiferenciasCajaService.instance;
      final todas = await svc.todas();
      final prov =
          todas.singleWhere((r) => r['liquidacion_id'] == 'liq-d2');
      expect(prov['monto'], 500.0);
      expect(prov['moneda'], 'CUP');
      expect(prov['entrenador_telegram_id'], 111);
      expect(prov['entrenador_nombre'], 'Gabriel');
      final delEntrenador = await svc.deEntrenador(111);
      expect(
          delEntrenador.map((r) => r['liquidacion_id']),
          contains('liq-d2'));
    });
  });

  group('DIN2-3-03 · la Caja del día valora por fila', () {
    test('una fila de diario con total ilegible no tumba la '
        'sección: la válida cuenta y la mala se cuenta',
        () async {
      await _preparar();
      final hoy = hoyHabanaIso();
      await LocalDb.instance.upsertMirrorTexto(
          'pagos_diarios',
          '1',
          {
            'id': 1,
            'fecha': hoy,
            'total': 'basura',
            'registrado_por': 111,
            'metodo': 'efectivo',
          },
          1);
      await LocalDb.instance.upsertMirrorTexto(
          'pagos_diarios',
          '2',
          {
            'id': 2,
            'fecha': hoy,
            'total': 300,
            'registrado_por': 111,
            'metodo': 'efectivo',
          },
          2);
      final r = await cargarCajaDia(fecha: hoy);
      expect(r.ok, isTrue);
      final foto = r.data!;
      expect(foto.fallosPorSeccion.containsKey('diarios'), isFalse);
      final diarios = foto.movimientos
          .where((m) => m.tipo == TipoMovimientoCajaDia.pagoDiario)
          .toList();
      expect(diarios, hasLength(1));
      expect(diarios.single.monto, 300);
      expect(foto.opsNoValoradas, greaterThanOrEqualTo(1));
    });
  });
}
