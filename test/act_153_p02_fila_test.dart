/// ACT-153 P-02 (DISEÑO_ACTIVIDAD §2.1/§4): el principio
/// monetario en la fila — el importe se viste por estado:
/// publicado verde con «+»; en cola, principal sin «+»;
/// gasto con «−»; sin importe en el dato, no se pinta ni
/// un «0».
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/actividad.dart';
import 'package:ironbody_gym/ui/diseno.dart';

import 'jornada_ayudas.dart';

Future<void> _feed(List<Map<String, dynamic>> filas) async {
  await LocalDb.instance
      .setMeta('sync_estado_actividad', jsonEncode(filas));
}

Map<String, dynamic> _fila(String hoy, String accion, String detalle,
        {double? cup, double? usd}) =>
    {
      'ts': '${hoy}T09:00:00-05:00',
      'captura_ts': '${hoy}T09:00:00-05:00',
      'actor': 'Duany',
      'rol': '',
      'accion': accion,
      'detalle': detalle,
      'cliente_id': 7,
      if (cup != null) 'monto_cup': cup,
      if (usd != null) 'monto_usd': usd,
    };

Future<void> _montar(WidgetTester tester) async {
  await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
  await jornadaDrenar(tester, vueltas: 10);
}

Color? _colorDe(WidgetTester tester, String texto) {
  final w = tester.widget<Text>(find.text(texto));
  return w.style?.color;
}

void main() {
  group('ACT-153 P-02 · vestidoImporteActividad (pura)', () {
    test('cobro publicado del feed: cobrado', () {
      expect(
          vestidoImporteActividad({
            'accion': 'pago_mensualidad',
            'detalle': 'X — 2000 CUP (mensual, efectivo)',
          }),
          VestidoImporte.cobrado);
    });

    test('cobro en cola: enCola, sea el estado que sea', () {
      for (final e in ['pendiente', 'enviada', 'error']) {
        expect(
            vestidoImporteActividad({
              'accion': 'pago_mensual',
              '_en_cola': true,
              '_estado_op': e,
            }),
            VestidoImporte.enCola,
            reason: e);
      }
    });

    test('fiado manda sobre cola y sobre feed', () {
      expect(
          vestidoImporteActividad({
            'accion': 'venta_suplemento',
            'es_fiado': 1,
            '_en_cola': true,
            '_estado_op': 'pendiente',
          }),
          VestidoImporte.fiado);
    });

    test('gasto: gasto, también en cola', () {
      expect(vestidoImporteActividad({'accion': 'gasto'}),
          VestidoImporte.gasto);
      expect(
          vestidoImporteActividad(
              {'accion': 'gasto', '_en_cola': true, '_estado_op': 'pendiente'}),
          VestidoImporte.gasto);
    });

    test('la anulación y la edición: sinCobro', () {
      expect(vestidoImporteActividad({'accion': 'anular_pago'}),
          VestidoImporte.sinCobro);
      expect(vestidoImporteActividad({'accion': 'editar_cliente'}),
          VestidoImporte.sinCobro);
    });

    test('la original anulada (P-05): anulada, sobre todo', () {
      expect(
          vestidoImporteActividad(
              {'accion': 'pago_mensualidad', '_anulada': true}),
          VestidoImporte.anulada);
    });
  });

  group('ACT-153 P-02 · la fila en pantalla', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    setUpAll(() async {
      await jornadaSetUpAll();
      await jornadaCargarRoboto();
    });

    Future<void> preparar(WidgetTester tester) async {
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

    testWidgets('publicado: verde con «+»', (tester) async {
      final hoy = hoyHabanaIso();
      await preparar(tester);
      await tester.runAsync(() => _feed([
            _fila(hoy, 'pago_mensualidad',
                'Cliente Siete — 2000 CUP (mensual, efectivo)',
                cup: 2000),
          ]));
      jornadaViewport(tester);
      await _montar(tester);
      await jornadaEsperar(tester, find.text('+2.000 CUP'));
      expect(_colorDe(tester, '+2.000 CUP'), AppColores.exito);
      expect(tester.takeException(), isNull);
    });

    testWidgets('en cola: principal, sin «+» ni verde', (tester) async {
      final hoy = hoyHabanaIso();
      await preparar(tester);
      await tester.runAsync(() async {
        await _feed([]);
        final db = await LocalDb.instance.db;
        await db.insert('ops_queue', {
          'op_uuid': 'op-cola-p02',
          'tipo': 'pago_mensual',
          'payload': jsonEncode({
            'cliente_id': 7,
            'periodo': 'mensual',
            'metodo': 'efectivo',
            'monto': 3000,
          }),
          'estado': 'pendiente',
          'creada_ts': '${hoy}T10:00:00-05:00',
          'telegram_id': 735772141,
        });
      });
      jornadaViewport(tester);
      await _montar(tester);
      await jornadaEsperar(tester, find.text('3.000 CUP'));
      // «3.000 CUP» a secas lo pintan DOS textos: el total
      // de la cabecera (verde, es su sitio) y la FILA en
      // cola. La fila es la que no puede ir en verde.
      final textos =
          tester.widgetList<Text>(find.text('3.000 CUP')).toList();
      expect(textos.length, 2,
          reason: 'fila en cola + total de cabecera');
      expect(
          textos.any((t) => t.style?.color != AppColores.exito),
          isTrue,
          reason: 'la fila en cola va en texto principal, no '
              'en el verde de lo cobrado y publicado');
      expect(find.text('+3.000 CUP'), findsNothing,
          reason: 'la fila en cola no lleva «+» (el subtotal '
              'del grupo va dentro de su Text.rich compuesto)');
      expect(tester.takeException(), isNull);
    });

    testWidgets('gasto: «−» en texto principal', (tester) async {
      final hoy = hoyHabanaIso();
      await preparar(tester);
      await tester.runAsync(() => _feed([
            _fila(hoy, 'gasto', 'Gasto — 1.500 CUP (arriendo)',
                cup: 1500),
          ]));
      jornadaViewport(tester);
      await _montar(tester);
      await jornadaEsperar(tester, find.text('−1.500 CUP'));
      expect(_colorDe(tester, '−1.500 CUP'), isNot(AppColores.exito));
      expect(tester.takeException(), isNull);
    });

    testWidgets('edición sin importe: no se pinta ni un «0»',
        (tester) async {
      final hoy = hoyHabanaIso();
      await preparar(tester);
      await tester.runAsync(() => _feed([
            _fila(hoy, 'editar_cliente', 'Edición de ficha'),
          ]));
      jornadaViewport(tester);
      await _montar(tester);
      await jornadaEsperar(tester, find.textContaining('Edición'));
      expect(find.textContaining('CUP'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
