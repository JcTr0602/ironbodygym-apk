/// ACT-153 P-01 + P-03 (DISEÑO_ACTIVIDAD §2.1/§4): el
/// método vive en R2, bajo el importe, siempre nombrado en
/// operaciones de dinero — y SALE de la línea del hecho
/// (L2), que queda Tipo · Hora · Actor. El método de la
/// cola se estampa desde el payload de la op.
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

Future<void> _montar(WidgetTester tester) async {
  await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
  await jornadaDrenar(tester, vueltas: 10);
}

Color? _colorDe(WidgetTester tester, String texto) =>
    tester.widget<Text>(find.text(texto)).style?.color;

void main() {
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

  testWidgets('cobro por transferencia: R2 azul y L2 sin método',
      (tester) async {
    final hoy = hoyHabanaIso();
    await preparar(tester);
    await tester.runAsync(() => _feed([
          {
            'ts': '${hoy}T09:00:00-05:00',
            'captura_ts': '${hoy}T09:00:00-05:00',
            'actor': 'Duany',
            'rol': '',
            'accion': 'pago_mensualidad',
            'detalle':
                'Cliente Siete — 5000 CUP (mensual, transferencia)',
            'cliente_id': 7,
            'monto_cup': 5000.0,
          },
        ]));
    jornadaViewport(tester);
    await _montar(tester);
    await jornadaEsperar(tester, find.text('Transferencia'));
    // R2: el método, en azulAgua, UNA sola vez (la fila).
    expect(find.text('Transferencia'), findsOneWidget);
    expect(_colorDe(tester, 'Transferencia'), AppColores.azulAgua);
    // L2 ya no lo nombra: ningún texto de la línea del
    // hecho lo contiene.
    final subtitulo = tester
        .widgetList<Text>(find.textContaining('· Duany'))
        .map((t) => t.data ?? '')
        .join(' ');
    expect(subtitulo, isNot(contains('Transferencia')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('cobro en efectivo: R2 «Efectivo» en secundario',
      (tester) async {
    final hoy = hoyHabanaIso();
    await preparar(tester);
    await tester.runAsync(() => _feed([
          {
            'ts': '${hoy}T09:00:00-05:00',
            'captura_ts': '${hoy}T09:00:00-05:00',
            'actor': 'Duany',
            'rol': '',
            'accion': 'pago_mensualidad',
            'detalle': 'Cliente Siete — 4000 CUP (mensual, efectivo)',
            'cliente_id': 7,
            'monto_cup': 4000.0,
          },
        ]));
    jornadaViewport(tester);
    await _montar(tester);
    await jornadaEsperar(tester, find.text('Efectivo'));
    expect(find.text('Efectivo'), findsOneWidget);
    expect(_colorDe(tester, 'Efectivo'),
        AppColores.textoSecundario(tester.element(find.text('Efectivo'))));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'inscripción en cola: el método sale del payload (metodo_pago)',
      (tester) async {
    final hoy = hoyHabanaIso();
    await preparar(tester);
    await tester.runAsync(() async {
      await _feed([]);
      final db = await LocalDb.instance.db;
      await db.insert('ops_queue', {
        'op_uuid': 'op-insc-p01',
        'tipo': 'inscribir',
        'payload': jsonEncode({
          'nombre': 'Ana Nueva',
          'periodo': 'mensual',
          'metodo_pago': 'transferencia',
          'monto': 5000,
        }),
        'estado': 'pendiente',
        'creada_ts': '${hoy}T10:00:00-05:00',
        'telegram_id': 735772141,
      });
    });
    jornadaViewport(tester);
    await _montar(tester);
    await jornadaEsperar(tester, find.text('Transferencia'));
    expect(_colorDe(tester, 'Transferencia'), AppColores.azulAgua);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fiado: R2 «Fiado» en alerta y R1 sin sufijo',
      (tester) async {
    final hoy = hoyHabanaIso();
    await preparar(tester);
    await tester.runAsync(() => _feed([
          {
            'ts': '${hoy}T09:00:00-05:00',
            'captura_ts': '${hoy}T09:00:00-05:00',
            'actor': 'Duany',
            'rol': '',
            'accion': 'venta_suplemento',
            'detalle': 'Creatina x1 — 3.000 CUP (fiado)',
            'cliente_id': 7,
            'es_fiado': 1,
            'monto_cup': 3000.0,
          },
        ]));
    jornadaViewport(tester);
    await _montar(tester);
    await jornadaEsperar(tester, find.text('Fiado'));
    expect(_colorDe(tester, 'Fiado'), AppColores.alerta);
    // El importe va a secas: el «· fiado» salió de R1.
    expect(find.text('3.000 CUP'), findsOneWidget);
    expect(find.textContaining('· fiado'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
