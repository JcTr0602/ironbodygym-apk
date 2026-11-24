/// Gestión 1.39 · adjudicación Hydrogen (Cola):
///
/// H2-03 (CONFIRMADO): faltaban en tiposOpDineroCola dos
/// tipos de dinero que el entrenador crea sin conexión —
/// 'venta_servicio' y 'saldar_fiado_suplemento' — y con
/// ellos un tercero de la misma familia, el reverso
/// 'revertir_venta_servicio': al no ser «de dinero» para
/// la Cola, un entrenador podía descartarlos sin permiso
/// del dueño (puedeCancelarOpCola) y, si los descartaba
/// el dueño, no pasaban por el diálogo con nota ni
/// dejaban constancia en descartes_dinero_cola (G15-01).
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/cola.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('H2-03 · tipos de dinero de la Cola', () {
    test('venta de servicio y saldo de fiado SON dinero', () {
      expect(esOpDineroCola('venta_servicio'), isTrue);
      expect(esOpDineroCola('saldar_fiado_suplemento'), isTrue);
      expect(esOpDineroCola('revertir_venta_servicio'), isTrue,
          reason: 'el reverso deshace una venta: descartarlo '
              'en silencio deja la venta viva');
    });

    test('un no-dueño NO puede cancelarlas; el dueño sí '
        '(con nota y registro, vía _cancelar)', () {
      for (final tipo in [
        'venta_servicio',
        'saldar_fiado_suplemento',
        'revertir_venta_servicio',
      ]) {
        expect(puedeCancelarOpCola(esDueno: false, tipo: tipo),
            isFalse,
            reason: '$tipo es dinero: solo el dueño descarta');
        expect(puedeCancelarOpCola(esDueno: true, tipo: tipo),
            isTrue);
      }
    });

    test('lo que no es dinero no cambia de régimen', () {
      expect(esOpDineroCola('editar_cliente'), isFalse);
      expect(
          puedeCancelarOpCola(esDueno: false, tipo: 'editar_cliente'),
          isTrue);
      // Y los de dinero de siempre siguen dentro.
      expect(esOpDineroCola('venta_suplemento'), isTrue);
      expect(esOpDineroCola('pago_mensual'), isTrue);
    });
  });

  group('H1-02 · el registro de descartes es SOLO del dueño', () {
    Future<void> sembrarRegistro(WidgetTester tester) async {
      await tester.runAsync(() async {
        await LocalDb.instance.setMeta(
            'descartes_dinero_cola',
            descartesDineroAMeta([
              {
                'uuid': 'hyd-desc-1',
                'tipo': 'pago_mensual',
                'etiqueta': 'Pago mensual',
                'nota': 'nota interna del dueño',
                'fecha': '2026-11-24T09:00:00-05:00',
              },
            ]));
      });
    }

    testWidgets('el entrenador no ve la tarjeta ni la nota; '
        'el dueño sí, y su «Entendido» limpia el registro',
        (tester) async {
      await jornadaPreparar(tester);
      await sembrarRegistro(tester);
      await jornadaSesionEntrenador(tester);
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await jornadaDrenar(tester, vueltas: 12);
      expect(find.textContaining('Se descartó'), findsNothing,
          reason: 'el registro vive hasta que el DUEÑO lo '
              'reconoce: el entrenador ni lo ve');
      expect(find.textContaining('nota interna del dueño'),
          findsNothing,
          reason: 'la nota del dueño no se filtra en el '
              'teléfono compartido');
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await jornadaDrenar(tester, vueltas: 4);
      await jornadaSesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await jornadaDrenar(tester, vueltas: 12);
      expect(find.textContaining('Se descartó 1 operación de dinero'),
          findsOneWidget);
      expect(find.textContaining('nota interna del dueño'),
          findsOneWidget);
      await tester.tap(find.text('Entendido'));
      await jornadaDrenar(tester, vueltas: 8);
      expect(find.textContaining('Se descartó'), findsNothing,
          reason: 'el dueño reconoció el registro y la '
              'tarjeta se retira');
      final meta = await tester.runAsync(() => LocalDb.instance
          .getMeta('descartes_dinero_cola'));
      expect(meta, '[]');
      expect(tester.takeException(), isNull);
    });
  });

  group('H1-05 · la autoría en la Cola falla CERRADO', () {
    Future<void> sembrarOps(WidgetTester tester) async {
      await tester.runAsync(() async {
        final db = await LocalDb.instance.db;
        await db.insert('ops_queue', {
          'op_uuid': 'hyd-sin-firma',
          'tipo': 'gasto',
          'payload': jsonEncode(
              {'concepto': 'CONCEPTO SIN FIRMA', 'monto': 100}),
          'estado': 'pendiente',
          'creada_ts': '2026-11-24T08:00:00-05:00',
          'telegram_id': null,
        });
        await db.insert('ops_queue', {
          'op_uuid': 'hyd-propia',
          'tipo': 'gasto',
          'payload': jsonEncode(
              {'concepto': 'CONCEPTO PROPIO', 'monto': 200}),
          'estado': 'pendiente',
          'creada_ts': '2026-11-24T08:05:00-05:00',
          'telegram_id': 1403501391,
        });
      });
    }

    testWidgets('el entrenador cuenta SOLO su op firmada: '
        'la sin firma no entra ni en su contador del héroe '
        '(el desglose ya la llamaba «sin autor conocido» y '
        'cancelar ya la rechazaba)', (tester) async {
      await jornadaPreparar(tester);
      await sembrarOps(tester);
      await jornadaSesionEntrenador(tester);
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await jornadaDrenar(tester, vueltas: 12);
      expect(find.text('1 elemento esperando conexión'),
          findsOneWidget,
          reason: 'de las 2 ops sembradas solo la firmada '
              'con SU telegram_id es suya: la sin firma no se '
              'le atribuye (falla CERRADO, como G11-02)');
      expect(find.text('2 elementos esperando conexión'),
          findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
