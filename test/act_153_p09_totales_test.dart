/// ACT-153 P-09 (DISEÑO_ACTIVIDAD §4): los totales no
/// suman las ops con problema — una op en error / a revisar
/// / rechazada con montos NO mueve el «Total cobrado» ni el
/// subtotal del día; la cola sana (pendiente/enviada) sí,
/// como siempre. Hasta la 1.52 la valoración de la cola no
/// miraba el estado.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/actividad.dart';

import 'jornada_ayudas.dart';

Future<void> _op(String uuid, String estado, double monto,
    String creadaTs) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'pago_mensual',
    'payload': jsonEncode({
      'cliente_id': 7,
      'periodo': 'mensual',
      'metodo': 'efectivo',
      'monto': monto,
    }),
    'estado': estado,
    'creada_ts': creadaTs,
    'telegram_id': 735772141,
  });
}

void main() {
  group('ACT-153 P-09 · conProblemaDeSubidaActividad (pura)', () {
    test('los tres estados con problema se reconocen', () {
      for (final e in ['error', 'necesita_revision', 'rechazada']) {
        expect(
            conProblemaDeSubidaActividad(
                {'_en_cola': true, '_estado_op': e}),
            isTrue,
            reason: e);
      }
    });

    test('la cola sana no es problema', () {
      for (final e in ['pendiente', 'enviada', '']) {
        expect(
            conProblemaDeSubidaActividad(
                {'_en_cola': true, '_estado_op': e}),
            isFalse,
            reason: e);
      }
    });

    test('una fila del feed nunca es «op con problema»', () {
      expect(conProblemaDeSubidaActividad({'_estado_op': 'error'}),
          isFalse);
      expect(conProblemaDeSubidaActividad({}), isFalse);
    });
  });

  group('ACT-153 P-09 · totales en pantalla', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    setUpAll(() async {
      await jornadaSetUpAll();
      await jornadaCargarRoboto();
    });

    testWidgets('una op en error con monto no mueve el total; '
        'una pendiente sana sí', (tester) async {
      final hoy = hoyHabanaIso();
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await tester.runAsync(() async {
        await LocalDb.instance.upsertMirror('clientes', 7, {
          'id': 7,
          'nombre': 'Cliente Siete',
          'estado': 'activo',
        }, 1);
        await LocalDb.instance.setMeta('sync_estado_actividad', '[]');
        await _op('op-error', 'error', 2000, '${hoy}T09:00:00-05:00');
        await _op(
            'op-pendiente', 'pendiente', 3000, '${hoy}T10:00:00-05:00');
      });
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      await jornadaEsperar(tester, find.textContaining('Pago mensual'));
      // Solo suma la pendiente sana (3.000). Con el defecto,
      // la de error también sumaba y el total diría 5.000.
      expect(find.textContaining('3.000'), findsWidgets);
      expect(find.textContaining('5.000'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
