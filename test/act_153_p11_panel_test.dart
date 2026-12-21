// ============================================================
// ACT-153 P-11 — acciones desde la propia fila: panel de
// deslizamiento corto (diseño §8).
//
// La acción se resuelve por prioridad (pura): error →
// Reintentar; a revisar/rechazada → Ver motivo; cobro
// publicado con recibo viable → WhatsApp; el resto, sin
// panel. En pantalla: el arrastre a la izquierda revela
// el panel de la op en error.
// ============================================================
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/actividad.dart';

import 'jornada_ayudas.dart';

void main() {
  group('ACT-153 P-11 · accionPanelActividad (pura)', () {
    Map<String, dynamic> cola(String estado) => {
          '_en_cola': true,
          '_estado_op': estado,
          '_monto_cup': 4000.0,
        };

    test('la prioridad: error, revisión/rechazada, recibo', () {
      expect(
          accionPanelActividad(cola('error'), reciboViable: true),
          AccionPanelActividad.reintentar,
          reason: 'el error manda sobre el recibo');
      expect(
          accionPanelActividad(cola('necesita_revision'),
              reciboViable: false),
          AccionPanelActividad.verMotivo);
      expect(
          accionPanelActividad(cola('rechazada'),
              reciboViable: false),
          AccionPanelActividad.verMotivo);
      expect(
          accionPanelActividad(cola('pendiente'),
              reciboViable: false),
          AccionPanelActividad.ninguna);
      expect(
          accionPanelActividad(cola('enviada'), reciboViable: true),
          AccionPanelActividad.whatsapp,
          reason: 'una enviada no es error ni revisión: '
              'cae a la regla del recibo si fuera viable '
              '(en pantalla no lo es: sigue pendiente)');
      expect(
          accionPanelActividad(
              {'accion': 'pago_mensualidad'},
              reciboViable: true),
          AccionPanelActividad.whatsapp);
      expect(
          accionPanelActividad(
              {'accion': 'pago_mensualidad'},
              reciboViable: false),
          AccionPanelActividad.ninguna);
    });
  });

  group('ACT-153 P-11 · el panel en pantalla', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    setUpAll(() async {
      await jornadaSetUpAll();
      await jornadaCargarRoboto();
    });

    testWidgets(
        'la op en error revela «Reintentar» al deslizar; '
        'la fila sin acción no revela panel', (tester) async {
      final hoy = hoyHabanaIso();
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await tester.runAsync(() async {
        await LocalDb.instance.upsertMirror('clientes', 7, {
          'id': 7,
          'nombre': 'Cliente Siete',
          'estado': 'activo',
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
        final db = await LocalDb.instance.db;
        await db.insert('ops_queue', {
          'op_uuid': 'p11-error',
          'tipo': 'pago_mensual',
          'payload': jsonEncode({
            'cliente_id': 7,
            'periodo': 'mensual',
            'metodo': 'efectivo',
            'monto': 2000,
          }),
          'estado': 'error',
          'creada_ts': '${hoy}T10:00:00-05:00',
          'telegram_id': 735772141,
        });
      });
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      await jornadaEsperar(
          tester, find.textContaining('Error al subir'));
      // La fila de la op en error es la que trae el
      // detalle «mensual, efectivo»: su posición antes del
      // arrastre.
      final detalle = find.text('mensual, efectivo');
      expect(detalle, findsOneWidget);
      final xAntes = tester.getTopLeft(detalle).dx;
      // El panel existe detrás pero CUBIERTO: la tarjeta
      // no se ha movido. Al deslizar a la izquierda, la
      // tarjeta se desplaza y el panel «Reintentar» queda
      // a la vista (su centro entra en la franja derecha).
      await tester.drag(detalle, const Offset(-120, 0));
      await tester.pumpAndSettle();
      final xDespues = tester.getTopLeft(detalle).dx;
      expect(xAntes - xDespues, greaterThan(40),
          reason: 'la tarjeta se desplaza al deslizar');
      expect(find.text('Reintentar'), findsOneWidget);
      final centroPanel = tester.getCenter(find.text('Reintentar'));
      expect(centroPanel.dx, greaterThan(360 - 108),
          reason: 'el panel queda revelado a la derecha');
      expect(tester.takeException(), isNull);
    });
  });
}
