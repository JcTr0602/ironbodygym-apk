// ============================================================
// ACT-153 P-10 — chips rápidos (Fiados / Transferencias /
// Con problema al subir) + chips de filtros activos.
//
// Diseño §7: fila de 36 dp solo si vive algún chip; conteo
// sobre el conjunto filtrado por periodo/búsqueda/hoja
// ANTES del chip; selección única (tocar el activo lo
// retira); chip en cero no aparece.
// ============================================================
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/actividad.dart';

import 'jornada_ayudas.dart';

Map<String, dynamic> _feed(String accion, String detalle,
        {double? cup, int? fiado, bool anulada = false}) =>
    {
      'accion': accion,
      'detalle': detalle,
      if (cup != null) '_monto_cup': cup,
      if (fiado != null) 'es_fiado': fiado,
      if (anulada) '_anulada': true,
    };

void main() {
  group('ACT-153 P-10 · predicados puros', () {
    test('fiados: es_fiado sin la original anulada', () {
      expect(
          esFiadoChipActividad(_feed(
              'venta_suplemento', 'Whey x1 — 3000 CUP (fiado)',
              cup: 3000, fiado: 1)),
          isTrue);
      expect(
          esFiadoChipActividad(_feed(
              'venta_suplemento', 'Whey x1 — 3000 CUP (fiado)',
              cup: 3000, fiado: 1, anulada: true)),
          isFalse);
      expect(
          esFiadoChipActividad(_feed(
              'pago_mensualidad', 'A — 4000 CUP (mensual, efectivo)',
              cup: 4000)),
          isFalse);
    });

    test('transferencias: método parseado, sin anuladas; '
        'tarjeta no entra', () {
      expect(
          esTransferenciaChipActividad(_feed('pago_mensualidad',
              'A — 5000 CUP (mensual, transferencia)',
              cup: 5000)),
          isTrue);
      expect(
          esTransferenciaChipActividad(_feed('pago_mensualidad',
              'A — 5000 CUP (mensual, tarjeta)',
              cup: 5000)),
          isFalse);
      expect(
          esTransferenciaChipActividad(_feed(
              'pago_mensualidad',
              'A — 5000 CUP (mensual, transferencia)',
              cup: 5000,
              anulada: true)),
          isFalse);
    });

    test('pasaChipRapidoActividad: sin chip todo pasa; '
        'problema es la noción P-09', () {
      final error = <String, dynamic>{
        'accion': 'pago_mensual',
        '_en_cola': true,
        '_estado_op': 'error',
        '_monto_cup': 4000.0,
      };
      final sana = _feed(
          'pago_mensualidad', 'A — 4000 CUP (mensual, efectivo)',
          cup: 4000);
      expect(pasaChipRapidoActividad(sana, null), isTrue);
      expect(pasaChipRapidoActividad(error, 'problema'), isTrue);
      expect(pasaChipRapidoActividad(sana, 'problema'), isFalse);
      expect(pasaChipRapidoActividad(error, 'fiados'), isFalse);
    });
  });

  group('ACT-153 P-10 · la fila de chips en pantalla', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    setUpAll(() async {
      await jornadaSetUpAll();
      await jornadaCargarRoboto();
    });

    testWidgets(
        'chips con conteo; tocar filtra; tocar el activo '
        'lo retira; el de cero no aparece', (tester) async {
      final hoy = hoyHabanaIso();
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await tester.runAsync(() async {
        await LocalDb.instance.upsertMirror('clientes', 7, {
          'id': 7,
          'nombre': 'Cliente Siete',
          'estado': 'activo',
        }, 1);
        Map<String, dynamic> fila(String hora, String accion,
                String detalle, double cup,
                {int fiado = 0}) =>
            {
              'ts': '${hoy}T$hora-05:00',
              'captura_ts': '${hoy}T$hora-05:00',
              'actor': 'Duany',
              'rol': '',
              'accion': accion,
              'detalle': detalle,
              'cliente_id': 7,
              'monto_cup': cup,
              'es_fiado': fiado,
            };
        await LocalDb.instance.setMeta(
            'sync_estado_actividad',
            jsonEncode([
              fila('09:00:00', 'pago_mensualidad',
                  'Cliente Siete — 4000 CUP (mensual, efectivo)',
                  4000),
              fila('10:00:00', 'pago_mensualidad',
                  'Cliente Siete — 5000 CUP (mensual, transferencia)',
                  5000),
              fila('11:00:00', 'venta_suplemento',
                  'Whey x1 — 3000 CUP (fiado)', 3000,
                  fiado: 1),
            ]));
      });
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      await jornadaEsperar(tester, find.text('Fiados'));
      expect(find.text('Transferencias'), findsOneWidget);
      // Sin ops con problema, ese chip no existe.
      expect(find.text('Con problema al subir'), findsNothing);
      // Tocar Fiados: la lista se queda con el fiado.
      await tester.tap(find.text('Fiados'));
      await tester.pumpAndSettle();
      expect(find.text('Fiado 3.000 CUP'), findsWidgets);
      expect(find.text('Efectivo +4.000 CUP'), findsNothing);
      // Tocar el activo lo retira: vuelve todo.
      await tester.tap(find.text('Fiados'));
      await tester.pumpAndSettle();
      expect(find.text('Efectivo +4.000 CUP'), findsWidgets);
      // Transferencias: solo su fila (su desglose manda).
      await tester.tap(find.text('Transferencias'));
      await tester.pumpAndSettle();
      expect(find.text('Transferencia +5.000 CUP'), findsWidgets);
      expect(find.text('Efectivo +4.000 CUP'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
