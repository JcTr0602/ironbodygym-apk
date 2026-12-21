/// ACT-153 R-03 (auditoría §6 / diseño §5): la valoración
/// de la cola EN LOTE — paridad exacta contra la valoración
/// individual (la precarga no cambia ni un resultado) y la
/// ventana de terminales: las rechazadas se acotan a las
/// 100 más recientes; los estados vivos, nunca.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/actividad.dart';

import 'jornada_ayudas.dart';

const _pr = <String, double>{
  'mensual': 4000,
  'transfer': 5000,
  'semanal': 1000,
  'quincenal': 2000,
  'menores': 3000,
  'diario': 500,
};

Map<String, dynamic> _op(String tipo, Map<String, dynamic> payload) =>
    {'tipo': tipo, 'payload': jsonEncode(payload)};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('ACT-153 R-03 · paridad lote ↔ individual', () {
    Future<void> sembrar(WidgetTester tester) async {
      await jornadaPreparar(tester);
      await tester.runAsync(() async {
        await LocalDb.instance.upsertMirror('clientes', 7, {
          'id': 7,
          'nombre': 'Casa Uno',
          'cuenta_casa': 1,
        }, 1);
        await LocalDb.instance.upsertMirror('clientes', 8, {
          'id': 8,
          'nombre': 'Normal Ocho',
        }, 1);
        await LocalDb.instance.upsertMirror('ventas_suplementos', 50, {
          'id': 50,
          'cantidad': 2,
          'precio': 1500,
          'moneda': 'CUP',
          'es_fiado': 1,
        }, 1);
      });
    }

    testWidgets('cobro de un Casa: 0 en ambas vías', (tester) async {
      await sembrar(tester);
      final op = _op('pago_mensual', {
        'cliente_id': 7,
        'periodo': 'mensual',
        'metodo': 'efectivo',
        'monto': 4000,
      });
      await tester.runAsync(() async {
        expect(await montoCobradoCupOpConPrecios(op, _pr), 0);
        expect(
            await montoCobradoCupOpConPrecios(op, _pr,
                casasPrecargadas: {7}, ventasPrecargadas: const {}),
            0);
      });
    });

    testWidgets('cobro normal: el mismo importe en ambas vías',
        (tester) async {
      await sembrar(tester);
      final op = _op('pago_mensual', {
        'cliente_id': 8,
        'periodo': 'mensual',
        'metodo': 'efectivo',
        'monto': 4000,
      });
      await tester.runAsync(() async {
        expect(await montoCobradoCupOpConPrecios(op, _pr), 4000);
        expect(
            await montoCobradoCupOpConPrecios(op, _pr,
                casasPrecargadas: {7}, ventasPrecargadas: const {}),
            4000);
      });
    });

    testWidgets('inscribir de un Casa (id como texto): 0 en ambas',
        (tester) async {
      await sembrar(tester);
      final op = _op('inscribir', {
        'cliente_id': '7',
        'periodo': 'mensual',
        'metodo_pago': 'efectivo',
        'monto': 4000,
      });
      await tester.runAsync(() async {
        expect(await montoCobradoCupOpConPrecios(op, _pr), 0);
        expect(
            await montoCobradoCupOpConPrecios(op, _pr,
                casasPrecargadas: {7}, ventasPrecargadas: const {}),
            0);
      });
    });

    testWidgets('saldar fiado: la venta precargada valora igual',
        (tester) async {
      await sembrar(tester);
      final op = _op('saldar_fiado_suplemento', {'venta_id': 50});
      await tester.runAsync(() async {
        final individual = await montoCobradoCupOpConPrecios(op, _pr);
        expect(individual, greaterThan(0),
            reason: 'la vía individual valora la venta del espejo');
        final filas =
            await LocalDb.instance.mirrorPorIds('ventas_suplementos', [50]);
        final lote = await montoCobradoCupOpConPrecios(op, _pr,
            casasPrecargadas: const {},
            ventasPrecargadas: {50: filas.first});
        expect(lote, individual);
      });
    });

    testWidgets('saldar fiado sin venta: 0 en ambas vías',
        (tester) async {
      await sembrar(tester);
      final op = _op('saldar_fiado_suplemento', {'venta_id': 99});
      await tester.runAsync(() async {
        expect(await montoCobradoCupOpConPrecios(op, _pr), 0);
        expect(
            await montoCobradoCupOpConPrecios(op, _pr,
                casasPrecargadas: const {}, ventasPrecargadas: const {}),
            0);
      });
    });
  });

  testWidgets('la ventana: 105 rechazadas + 1 pendiente = 101 mov',
      (tester) async {
    final hoy = hoyHabanaIso();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('clientes', 7, {
        'id': 7,
        'nombre': 'Cliente Siete',
        'estado': 'activo',
      }, 1);
      await LocalDb.instance
          .setMeta('sync_estado_actividad', jsonEncode([]));
      final db = await LocalDb.instance.db;
      for (var i = 0; i < 105; i++) {
        await db.insert('ops_queue', {
          'op_uuid': 'op-rech-r03-$i',
          'tipo': 'pago_mensual',
          'payload': jsonEncode({
            'cliente_id': 7,
            'periodo': 'mensual',
            'metodo': 'efectivo',
            'monto': 2000,
          }),
          'estado': 'rechazada',
          'creada_ts':
              '${hoy}T${(i % 12).toString().padLeft(2, '0')}:00:00-05:00',
          'telegram_id': 735772141,
        });
      }
      await db.insert('ops_queue', {
        'op_uuid': 'op-pend-r03',
        'tipo': 'pago_mensual',
        'payload': jsonEncode({
          'cliente_id': 7,
          'periodo': 'mensual',
          'metodo': 'efectivo',
          'monto': 2000,
        }),
        'estado': 'pendiente',
        'creada_ts': '${hoy}T13:00:00-05:00',
        'telegram_id': 735772141,
      });
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
    await jornadaDrenar(tester, vueltas: 12);
    await jornadaEsperar(tester, find.textContaining('101 mov'));
    expect(find.textContaining('106 mov'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
