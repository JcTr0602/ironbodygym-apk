/// ACT-153 P-07 (DISEÑO_ACTIVIDAD §2.6/§4): el desglose
/// por método compartido — segmentos con regla de cero
/// estricta, fiado sin «+», bimoneda sin convertir, y las
/// guardas P-09/P-05 nacidas dentro del cálculo.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/actividad.dart';

import 'jornada_ayudas.dart';

Map<String, dynamic> _feed(String accion, String detalle,
        {double? cup, double? usd, int? fiado}) =>
    {
      'accion': accion,
      'detalle': detalle,
      if (cup != null) '_monto_cup': cup,
      if (usd != null) '_monto_usd': usd,
      if (fiado != null) 'es_fiado': fiado,
    };

void main() {
  group('ACT-153 P-07 · desgloseMetodoActividad (puro)', () {
    test('día solo-efectivo: solo dice Efectivo', () {
      final items = [
        _feed('pago_mensualidad', 'A — 4000 CUP (mensual, efectivo)',
            cup: 4000),
        _feed('pago_mensualidad', 'B — 14000 CUP (mensual, efectivo)',
            cup: 14000),
      ];
      expect(segmentosDesgloseActividad(items),
          ['Efectivo +18.000 CUP']);
    });

    test('día sin dinero: sin línea 2', () {
      final items = [
        _feed('editar_cliente', 'Edición de ficha'),
        _feed('gasto', 'Gasto — 1500 CUP (arriendo)', cup: 1500),
      ];
      expect(segmentosDesgloseActividad(items), isEmpty,
          reason: 'ni la edición ni el gasto son cobro: la '
              'línea 2 no existe');
    });

    test('bimoneda: un segmento por moneda, sin convertir', () {
      final items = [
        _feed('pago_mensualidad', 'A — 5000 CUP (mensual, transferencia)',
            cup: 5000),
        _feed('venta_suplemento', 'Whey x1 — 30 USD', usd: 30),
      ];
      final d = desgloseMetodoActividad(items);
      expect(d.transferencia, (5000.0, 0.0));
      expect(d.efectivo, (0.0, 30.0),
          reason: 'la venta sin método nombrado cae en el '
              'defecto Efectivo, en SU moneda');
      expect(segmentosDesgloseActividad(items),
          ['Efectivo +30 USD', 'Transferencia +5.000 CUP']);
    });

    test('fiado: su bucket, sin «+», por su importe', () {
      final items = [
        _feed('venta_suplemento', 'Whey x1 — 3000 CUP (fiado)',
            cup: 3000, fiado: 1),
        {
          'accion': 'venta_suplemento',
          'detalle': '',
          '_en_cola': true,
          '_estado_op': 'pendiente',
          'es_fiado': 1,
          '_monto_cup': 0.0,
          '_monto_fiado_cup': 1500.0,
        },
      ];
      expect(segmentosDesgloseActividad(items), ['Fiado 4.500 CUP']);
    });

    test('las guardas: con problema y anulada no suman', () {
      final items = [
        {
          'accion': 'pago_mensual',
          'detalle': '',
          '_en_cola': true,
          '_estado_op': 'error',
          '_monto_cup': 9000.0,
        },
        _feed('pago_mensualidad', 'A — 4000 CUP (mensual, efectivo)',
            cup: 4000)
          ..['_anulada'] = true,
        _feed('pago_mensualidad', 'B — 2000 CUP (mensual, efectivo)',
            cup: 2000),
      ];
      expect(segmentosDesgloseActividad(items),
          ['Efectivo +2.000 CUP']);
    });

    test('saldar fiado EN COLA suma en su método (defecto '
        'efectivo); el del feed sigue el universo del subtotal',
        () {
      // La op de saldo en cola SÍ suma en el subtotal (su
      // valoración, sin puerta de tipo): el desglose la
      // recoge en su método. La fila PUBLICADA de saldo no
      // es «cobro» para esCobroServidor — ni el subtotal ni
      // el desglose la cuentan: el universo es el mismo y
      // la conciliación cuadra.
      final enCola = [
        {
          'accion': 'saldar_fiado_suplemento',
          'detalle': '',
          '_en_cola': true,
          '_estado_op': 'pendiente',
          '_monto_cup': 2500.0,
        },
      ];
      expect(segmentosDesgloseActividad(enCola),
          ['Efectivo +2.500 CUP']);
      final enFeed = [
        {
          'accion': 'saldar_fiado_suplemento_sync',
          'detalle': 'fiado saldado: Whey x1 — 2500 CUP (vía APK)',
          'es_fiado': 0,
          '_monto_cup': 2500.0,
        },
      ];
      expect(segmentosDesgloseActividad(enFeed), isEmpty);
    });
  });

  group('ACT-153 P-07 · la cabecera en pantalla', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    setUpAll(() async {
      await jornadaSetUpAll();
      await jornadaCargarRoboto();
    });

    testWidgets('la línea 2 del grupo desglosa por método',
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
        Map<String, dynamic> fila(String hora, String detalle,
                double cup) =>
            {
              'ts': '${hoy}T$hora-05:00',
              'captura_ts': '${hoy}T$hora-05:00',
              'actor': 'Duany',
              'rol': '',
              'accion': 'pago_mensualidad',
              'detalle': detalle,
              'cliente_id': 7,
              'monto_cup': cup,
            };
        await LocalDb.instance.setMeta(
            'sync_estado_actividad',
            jsonEncode([
              fila('09:00:00',
                  'Cliente Siete — 4000 CUP (mensual, efectivo)', 4000),
              fila('10:00:00',
                  'Cliente Siete — 5000 CUP (mensual, transferencia)',
                  5000),
            ]));
      });
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      await jornadaEsperar(tester, find.text('Efectivo +4.000 CUP'));
      expect(find.text('Transferencia +5.000 CUP'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
