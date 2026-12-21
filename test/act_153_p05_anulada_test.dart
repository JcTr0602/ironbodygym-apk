/// ACT-153 P-05 (DISEÑO_ACTIVIDAD §2.5/§4): la pareja de
/// filas de la anulación — la original gana el distintivo
/// «Anulada» y el importe tachado, y deja de sumar; el
/// cruce es EXACTO O NADA: con dos originales idénticos no
/// se marca ninguno. Canales: el detalle publicado y el
/// estructural (payload de la op en cola → espejo → uuid).
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/actividad.dart';

import 'jornada_ayudas.dart';

Map<String, dynamic> _cobro(String hoy, {String? uuid}) => {
      'ts': '${hoy}T09:00:00-05:00',
      'captura_ts': '${hoy}T09:00:00-05:00',
      'actor': 'Duany',
      'rol': '',
      'accion': 'pago_mensualidad',
      'detalle': 'Cliente Siete — 4000 CUP (mensual, efectivo)',
      'cliente_id': 7,
      'monto_cup': 4000.0,
      if (uuid != null) 'op_uuid': uuid,
    };

Map<String, dynamic> _anulacion(String hoy) => {
      'ts': '${hoy}T11:00:00-05:00',
      'captura_ts': '${hoy}T11:00:00-05:00',
      'actor': 'Duany',
      'rol': '',
      'accion': 'anular_pago_sync',
      'detalle': 'Pago anulado: Cliente Siete — 4000 CUP '
          '(mensual, efectivo) (vía APK)',
      'cliente_id': 7,
    };

Future<void> _base(WidgetTester tester) async {
  await jornadaPreparar(tester);
  await jornadaSesionDueno(tester);
  await tester.runAsync(() async {
    await LocalDb.instance.upsertMirror('clientes', 7, {
      'id': 7,
      'nombre': 'Cliente Siete',
      'estado': 'activo',
    }, 1);
  });
}

Future<void> _montar(WidgetTester tester) async {
  await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
  await jornadaDrenar(tester, vueltas: 10);
}

void main() {
  group('ACT-153 P-05 · núcleos (puros)', () {
    test('el núcleo quita prefijo y coletilla', () {
      expect(
          nucleoDeAnulacionActividad('Pago anulado: Ana — 4000 CUP '
              '(mensual, efectivo) (vía APK)'),
          'Ana — 4000 CUP (mensual, efectivo)');
      expect(
          nucleoDeAnulacionActividad('Venta anulada: Whey x2 — '
              '3000 CUP (vía APK)'),
          'Whey x2 — 3000 CUP');
      expect(nucleoDeAnulacionActividad('Pago mensual'), '');
      expect(
          nucleoDetalleActividad('Ana — 4000 CUP (mensual, efectivo)'),
          'Ana — 4000 CUP (mensual, efectivo)');
    });
  });

  group('ACT-153 P-05 · la pareja en pantalla', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    setUpAll(() async {
      await jornadaSetUpAll();
      await jornadaCargarRoboto();
    });

    testWidgets('cruce exacto: distintivo, tachado y no suma',
        (tester) async {
      final hoy = hoyHabanaIso();
      await _base(tester);
      await tester.runAsync(() async {
        await LocalDb.instance.setMeta(
            'sync_estado_actividad',
            jsonEncode([_cobro(hoy), _anulacion(hoy)]));
      });
      jornadaViewport(tester);
      await _montar(tester);
      await jornadaEsperar(tester, find.text('Anulada'));
      // El importe de la original va tachado; el de la
      // anulación, no.
      final importes =
          tester.widgetList<Text>(find.text('4.000 CUP')).toList();
      expect(
          importes
              .where((t) =>
                  t.style?.decoration == TextDecoration.lineThrough)
              .length,
          1,
          reason: 'solo la original anulada va tachada');
      // Y no suma: el total sigue «Sin cobros».
      expect(find.text('Sin cobros'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('cruce ambiguo: dos originales idénticos, '
        'ninguno se marca', (tester) async {
      final hoy = hoyHabanaIso();
      await _base(tester);
      await tester.runAsync(() async {
        await LocalDb.instance.setMeta(
            'sync_estado_actividad',
            jsonEncode([
              _cobro(hoy),
              {..._cobro(hoy), 'ts': '${hoy}T09:30:00-05:00'},
              _anulacion(hoy),
            ]));
      });
      jornadaViewport(tester);
      await _montar(tester);
      await jornadaEsperar(tester, find.textContaining('Pago anulado'));
      expect(find.text('Anulada'), findsNothing,
          reason: 'con dos candidatos idénticos, el cruce no '
              'puede saber cuál es: no marca nada');
      // Y ambos siguen sumando (ninguno quedó anulado).
      expect(find.text('8.000 CUP'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('canal estructural: la op en cola anula por '
        'pago_id → espejo → op_uuid', (tester) async {
      final hoy = hoyHabanaIso();
      await _base(tester);
      await tester.runAsync(() async {
        await LocalDb.instance.upsertMirror('pagos', 900, {
          'id': 900,
          'cliente_id': 7,
          'op_uuid': 'op-cobro-x',
          'fecha': hoy,
          'monto': 4000,
        }, 1);
        await LocalDb.instance.setMeta('sync_estado_actividad',
            jsonEncode([_cobro(hoy, uuid: 'op-cobro-x')]));
        final db = await LocalDb.instance.db;
        await db.insert('ops_queue', {
          'op_uuid': 'op-anula-x',
          'tipo': 'anular_pago',
          'payload': jsonEncode({'pago_id': 900}),
          'estado': 'pendiente',
          'creada_ts': '${hoy}T11:00:00-05:00',
          'telegram_id': 735772141,
        });
      });
      jornadaViewport(tester);
      await _montar(tester);
      await jornadaEsperar(tester, find.text('Anulada'));
      expect(find.text('Sin cobros'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
