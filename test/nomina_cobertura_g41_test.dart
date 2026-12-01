/// FIX-NOMINA-COBERTURA-G41 (1.41): la banda de Nómina
/// enseña junto a la base la línea «Con el mes pagado: M»
/// (cobertura), para que no se confundan: la base cuenta
/// pagos de mensualidad FECHADOS en el mes
/// (NominaCalc.clientesQuePagaronElMes, regla cerrada de
/// Jc que aquí NO se toca); la cobertura cuenta clientes
/// con el mes pagado según su pagado_hasta vigente
/// (NominaCalc.conteoConMesPagado). El 2026-12-01 la base
/// de diciembre era 0 y la cobertura 125, y en la pantalla
/// parecían la misma cifra.
///
/// Cazador: (1) la función pura de conteo con filas
/// sintéticas del espejo; (2) la línea aparece en la banda
/// de la pantalla con la cifra de la semilla.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/nomina_calc.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/nomina.dart';

import 'jornada_ayudas.dart';

void main() {
  group('NominaCalc.conteoConMesPagado (pref 2026-12)', () {
    int cuenta(Map<String, dynamic> fila) =>
        NominaCalc.conteoConMesPagado([fila], '2026-12');

    test('cuenta al activo con cobertura que alcanza el mes', () {
      // El borde exacto: pagado_hasta el primer día del mes.
      expect(
          cuenta({'estado': 'activo', 'pagado_hasta': '2026-12-01'}),
          1);
      expect(
          cuenta({'estado': 'activo', 'pagado_hasta': '2026-12-15'}),
          1);
      // Cobertura que pasa del mes (pagó también enero).
      expect(
          cuenta({'estado': 'activo', 'pagado_hasta': '2027-01-31'}),
          1);
      // ISO con hora: manda la fecha Habana del parseo de la
      // casa (mediodía UTC, sin ambigüedad de borde).
      expect(
          cuenta({
            'estado': 'activo',
            'pagado_hasta': '2026-12-15T12:00:00Z'
          }),
          1);
      // Sin estado: la lectura de mirrorPorEstado lo trata
      // como activo (filas viejas sin el campo).
      expect(cuenta({'pagado_hasta': '2026-12-20'}), 1);
    });

    test('no cuenta al vencido antes de empezar el mes', () {
      expect(
          cuenta({'estado': 'activo', 'pagado_hasta': '2026-11-30'}),
          0);
      expect(
          cuenta({'estado': 'activo', 'pagado_hasta': '2025-12-31'}),
          0);
    });

    test('no cuenta a las Cuentas a la Casa (1, true o texto)', () {
      for (final flag in [1, true, '1']) {
        expect(
            cuenta({
              'estado': 'activo',
              'cuenta_casa': flag,
              'pagado_hasta': '2027-06-30',
            }),
            0,
            reason: 'cuenta_casa=$flag no debe contar');
      }
      // Y con el flag en 0 o ausente, sí cuenta.
      expect(
          cuenta({
            'estado': 'activo',
            'cuenta_casa': 0,
            'pagado_hasta': '2027-06-30',
          }),
          1);
    });

    test('no cuenta a quien no está activo', () {
      expect(
          cuenta({'estado': 'eliminado', 'pagado_hasta': '2027-06-30'}),
          0);
      expect(
          cuenta({'estado': 'inactivo', 'pagado_hasta': '2027-06-30'}),
          0);
    });

    test('sin pagado_hasta interpretable no cuenta', () {
      expect(cuenta({'estado': 'activo'}), 0);
      expect(cuenta({'estado': 'activo', 'pagado_hasta': null}), 0);
      expect(cuenta({'estado': 'activo', 'pagado_hasta': ''}), 0);
      expect(cuenta({'estado': 'activo', 'pagado_hasta': 'basura'}), 0);
      // Fecha con formato pero inexistente (32 de diciembre):
      // el parseo de la casa la rechaza, no se interpreta.
      expect(
          cuenta({'estado': 'activo', 'pagado_hasta': '2026-12-32'}),
          0);
    });

    test('el conteo agrega solo las filas que cumplen todo', () {
      final filas = <Map<String, dynamic>>[
        {'estado': 'activo', 'pagado_hasta': '2026-12-01'},
        {'estado': 'activo', 'pagado_hasta': '2026-12-15'},
        {'estado': 'activo', 'pagado_hasta': '2027-01-31'},
        {'pagado_hasta': '2026-12-20'},
        {'estado': 'activo', 'pagado_hasta': '2026-11-30'},
        {
          'estado': 'activo',
          'cuenta_casa': 1,
          'pagado_hasta': '2027-06-30'
        },
        {'estado': 'eliminado', 'pagado_hasta': '2027-06-30'},
        {'estado': 'activo'},
      ];
      expect(NominaCalc.conteoConMesPagado(filas, '2026-12'), 4);
      expect(NominaCalc.conteoConMesPagado(const [], '2026-12'), 0);
    });

    test('el prefijo manda: la misma fila entra o no según el mes',
        () {
      final fila = {'estado': 'activo', 'pagado_hasta': '2026-12-31'};
      expect(NominaCalc.conteoConMesPagado([fila], '2026-12'), 1);
      expect(NominaCalc.conteoConMesPagado([fila], '2027-01'), 0);
    });
  });

  group('La banda de Nómina enseña la cobertura', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    setUpAll(() async {
      await jornadaSetUpAll();
      await jornadaCargarRoboto();
    });

    testWidgets(
        'G41-COB · el dueño ve «Con el mes pagado: 2» con la '
        'semilla (al día y borde cuentan; vencido, Casa y '
        'eliminado no)', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      final hoy = hoyHabanaIso();
      final pref = hoy.substring(0, 7);
      final primerDia = '$pref-01';
      final y = int.parse(hoy.substring(0, 4));
      final m = int.parse(hoy.substring(5, 7));
      final ultimoAnteriorDate = DateTime(y, m, 0);
      String dos(int v) => v.toString().padLeft(2, '0');
      final ultimoAnterior = '${ultimoAnteriorDate.year}-'
          '${dos(ultimoAnteriorDate.month)}-'
          '${dos(ultimoAnteriorDate.day)}';
      await tester.runAsync(() async {
        await LocalDb.instance.setMeta(
            'usuarios_apk',
            jsonEncode([
              {
                'id': 'duany',
                'username': 'duany',
                'nombre': 'Duany',
                'telegram_id': 969869611,
              },
              {
                'id': 'gabriel',
                'username': 'gabriel',
                'nombre': 'Gabriel',
                'telegram_id': 1403501391,
              },
            ]));
        final clientes = <int, Map<String, dynamic>>{
          // Al día (pagado_hasta hoy): cuenta.
          501: {
            'id': 501,
            'nombre': 'Al Dia',
            'estado': 'activo',
            'pagado_hasta': hoy,
          },
          // Borde: pagado_hasta el primer día del mes: cuenta.
          502: {
            'id': 502,
            'nombre': 'Borde',
            'estado': 'activo',
            'pagado_hasta': primerDia,
          },
          // Vencido el último día del mes anterior: no cuenta.
          503: {
            'id': 503,
            'nombre': 'Vencido',
            'estado': 'activo',
            'pagado_hasta': ultimoAnterior,
          },
          // Cuenta a la Casa con cobertura larga: no cuenta.
          504: {
            'id': 504,
            'nombre': 'Casa',
            'estado': 'activo',
            'cuenta_casa': 1,
            'pagado_hasta': '2030-06-30',
          },
          // Cáscara eliminada con cobertura larga: no cuenta.
          505: {
            'id': 505,
            'nombre': 'Eliminado',
            'estado': 'eliminado',
            'pagado_hasta': '2030-06-30',
          },
        };
        for (final e in clientes.entries) {
          await LocalDb.instance
              .upsertMirror('clientes', e.key, e.value, 1);
        }
      });
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const NominaScreen(),
      ));
      await jornadaEsperar(tester, find.text('NETO TOTAL DEL MES'));
      await jornadaEsperar(tester, find.text('Con el mes pagado: 2'));
    });
  });
}
