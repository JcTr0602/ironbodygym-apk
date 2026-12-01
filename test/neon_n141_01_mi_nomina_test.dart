/// Correcciones del pase Neon N141-01 (Gestión 1.41),
/// adjudicación ADJ_N141-01 — Mi Nómina.
///
/// N141-01-03 (ALTO): en un mes liquidado, la fila «Base»
/// salía de la foto congelada (150) pero «Cómo se calcula
/// tu base» y el recibo se componían con el conteo y la
/// tarifa VIVOS (250 tras el cambio del día 1): la misma
/// tarjeta decía las dos cosas. La foto SÍ trae la tarifa
/// (`tarifa_por_cliente`); ahora la explicación y el
/// recibo se componen con las cifras de la foto.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/permisos_entrenador.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/mi_nomina.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'jornada_ayudas.dart';

const _tidGabriel = 1403501391;

String _prefAnterior() {
  final hoy = hoyHabanaIso();
  final d = DateTime(
      int.parse(hoy.substring(0, 4)), int.parse(hoy.substring(5, 7)) - 1);
  return '${d.year}-${d.month.toString().padLeft(2, '0')}';
}

Future<void> _permisosGabrielConCifras() async {
  final prefs = await SharedPreferences.getInstance();
  // El juego completo de la siembra de jornada MÁS
  // can_ver_cifras: sobrescribir solo con la clave de
  // cifras tumba can_view_payroll y la pantalla cae en
  // su candado («No tienes permiso para ver tu nómina»).
  await prefs.setString(
      'cache_permisos_entrenador_json@gabriel',
      jsonEncode({
        'can_cobrar_pagos': true,
        'can_inscribir_clientes': true,
        'can_editar_fichas': true,
        'can_gestionar_turnos': true,
        'can_registrar_gastos': true,
        'can_vender_suplementos': true,
        'can_view_payroll': true,
        'can_ver_cifras': true,
      }));
  await prefs.setBool('cache_entrenador_activo@gabriel', true);
  await prefs.setBool(
      'cache_entrenador_habilitado@gabriel', true);
  PermisosEntrenador().limpiar();
  await PermisosEntrenador().cargar();
}

/// Siembra el mes anterior liquidado para Gabriel con su
/// foto a tarifa 150 (base 3.000 = 20 × 150) y la tarifa
/// viva a 250.
Future<void> _semillaMesLiquidado(
    WidgetTester tester, String pref) async {
  await tester.runAsync(() async {
    await LocalDb.instance.setMeta(
        'usuarios_apk',
        jsonEncode([
          {
            'id': 'gabriel',
            'username': 'gabriel',
            'nombre': 'Gabriel',
            'telegram_id': _tidGabriel,
          },
        ]));
    await LocalDb.instance.setConfigNegocio(
        'pago_entrenador_por_cliente', '250', 'test');
    await LocalDb.instance.upsertMirrorTexto(
        'nomina_liquidada', '$pref|gabriel', {
      'id': '$pref|gabriel',
      'mes': pref,
      'entrenador': 'gabriel',
      'entrenador_telegram_id': _tidGabriel,
    }, 10);
    await LocalDb.instance.upsertMirrorTexto(
        'nomina_liquidada_snapshot', '$pref|gabriel', {
      'id': '$pref|gabriel',
      'mes': pref,
      'entrenador': 'gabriel',
      'entrenador_telegram_id': _tidGabriel,
      'base': 3000,
      'tarifa_por_cliente': 150,
      'bonos': 0,
      'comisiones': 0,
      'adelantos': 0,
      'deuda_entrante': 0,
      'neto': 3000,
    }, 11);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'N141-01-03 · mes liquidado: «Cómo se calcula tu base» '
      'explica con la FOTO (150), no con la tarifa viva (250)',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    await _permisosGabrielConCifras();
    final pref = _prefAnterior();
    await _semillaMesLiquidado(tester, pref);
    tester.view.physicalSize = const Size(420, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        const MaterialApp(home: MiNominaScreen()));
    await jornadaDrenar(tester, vueltas: 14);
    // Al mes anterior con el selector de la cabecera.
    await tester.tap(find.byTooltip('Mes anterior'));
    await jornadaDrenar(tester, vueltas: 14);
    await jornadaEsperar(
        tester, find.text('Cómo se calcula tu base'));
    await tester.tap(find.text('Cómo se calcula tu base'));
    await jornadaDrenar(tester, vueltas: 6);
    final explicaciones = tester
        .widgetList<Text>(find.textContaining('clientes que pagaron'))
        .map((t) => t.data ?? '')
        .toList();
    expect(explicaciones, hasLength(1));
    expect(explicaciones.single, contains('× 150 CUP = 3000 CUP'));
    expect(explicaciones.single, isNot(contains('250')));
  });

  testWidgets(
      'N141-01-04a · liquidación SIN foto legible (fila '
      'legada sin importes): el sello NO dice congelada',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    await _permisosGabrielConCifras();
    final pref = _prefAnterior();
    await tester.runAsync(() async {
      await LocalDb.instance.setMeta(
          'usuarios_apk',
          jsonEncode([
            {
              'id': 'gabriel',
              'username': 'gabriel',
              'nombre': 'Gabriel',
              'telegram_id': _tidGabriel,
            },
          ]));
      await LocalDb.instance.upsertMirrorTexto(
          'nomina_liquidada', '$pref|gabriel', {
        'id': '$pref|gabriel',
        'mes': pref,
        'entrenador': 'gabriel',
        'entrenador_telegram_id': _tidGabriel,
      }, 10);
      // La fila de foto existe pero SIN importes (legado):
      // importesDeFotoLiquidacion devuelve null y las
      // cifras que se enseñan son las vivas.
      await LocalDb.instance.upsertMirrorTexto(
          'nomina_liquidada_snapshot', '$pref|gabriel', {
        'id': '$pref|gabriel',
        'mes': pref,
        'entrenador': 'gabriel',
        'entrenador_telegram_id': _tidGabriel,
      }, 11);
    });
    tester.view.physicalSize = const Size(420, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        const MaterialApp(home: MiNominaScreen()));
    await jornadaDrenar(tester, vueltas: 14);
    await tester.tap(find.byTooltip('Mes anterior'));
    await jornadaDrenar(tester, vueltas: 14);
    await jornadaEsperar(
        tester, find.textContaining('VISTA PREVIA EN VIVO'));
    expect(find.text('LIQUIDACIÓN CONGELADA'), findsNothing);
  });

  testWidgets(
      'N141-01-04b · liquidación CON foto de importes: el '
      'sello dice LIQUIDACIÓN CONGELADA',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    await _permisosGabrielConCifras();
    final pref = _prefAnterior();
    await _semillaMesLiquidado(tester, pref);
    tester.view.physicalSize = const Size(420, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        const MaterialApp(home: MiNominaScreen()));
    await jornadaDrenar(tester, vueltas: 14);
    await tester.tap(find.byTooltip('Mes anterior'));
    await jornadaDrenar(tester, vueltas: 14);
    await jornadaEsperar(
        tester, find.text('LIQUIDACIÓN CONGELADA'));
  });

  group('N141-01-03 · textoReciboNomina con base de foto', () {
    test('el desglose se imprime si cuadra con la base '
        'congelada', () {
      final r = textoReciboNomina(
        pref: '2026-11',
        clientesPagados: 20,
        tarifa: 150,
        baseFoto: 3000,
        dosis: 0,
        comision: 0,
        adelantosMes: 0,
        deudaEntrante: 0,
        sello: 'SELLO',
        syncTexto: 'SYNC',
      );
      expect(r, contains('Base: 20 clientes × 150 ='));
      expect(r, contains('NETO ESTIMADO'));
    });

    test('con base de foto y desglose vivo que NO cuadra, '
        'la línea va sin desglose (no se inventa)', () {
      final r = textoReciboNomina(
        pref: '2026-11',
        clientesPagados: 2,
        tarifa: 250,
        baseFoto: 3000,
        dosis: 0,
        comision: 0,
        adelantosMes: 0,
        deudaEntrante: 0,
        sello: 'SELLO',
        syncTexto: 'SYNC',
      );
      expect(r, isNot(contains('× 250')));
      expect(r, contains('Base:'));
    });

    test('sin baseFoto, el comportamiento de siempre '
        '(conteo × tarifa)', () {
      final r = textoReciboNomina(
        pref: '2026-12',
        clientesPagados: 2,
        tarifa: 250,
        dosis: 0,
        comision: 0,
        adelantosMes: 0,
        deudaEntrante: 0,
        sello: 'SELLO',
        syncTexto: 'SYNC',
      );
      expect(r, contains('Base: 2 clientes × 250 ='));
    });
  });
}
