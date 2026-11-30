/// Corrección ronda 3 (Neon · gestion-tipo-sis) — Adelantos
/// de Nómina, tres defectos del pliegue:
/// 1. Con movimientos que se compensan (adelanto de 1000 y
///    su reverso de −1000) el subtítulo rezaba «−0 CUP».
/// 2. Sin movimientos, el pliegue mostraba DOS botones para
///    la misma acción («Registrar» en la cabecera y
///    «Registrar adelanto» junto al texto de vacío).
/// 3. Esa fila de vacío (texto + botón sin Flexible)
///    desbordaba en ancho estrecho con la letra a 1,45×.
///
/// Y la regresión de dinero que no debe moverse: el neto
/// del mes trata el adelanto y su reverso como lo que son
/// — se cancelan: neto total = base de los dos (150 × 2).
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/nomina.dart';

import 'jornada_ayudas.dart';

const _tidGabriel = 1403501391;

/// 1.41 (G41): el pliegue se llama «Movimientos y
/// ajustes» en las dos tarjetas (funde adelantos y bonos
/// del entrenador); se distingue por el orden en que la
/// pantalla pinta las tarjetas: Duany primero, Gabriel
/// después.
Finder _pliegueAdelantos(String nombre) {
  final tiles = find.ancestor(
    of: find.text('Movimientos y ajustes'),
    matching: find.byType(ExpansionTile),
  );
  return nombre == 'Duany' ? tiles.first : tiles.last;
}

Finder _tituloPliegue(String nombre) {
  final t = find.text('Movimientos y ajustes');
  return nombre == 'Duany' ? t.first : t.last;
}

/// Baja la lista principal hasta que [finder] se
/// construye (la lista de Nómina es perezosa). El orden
/// importa: solo se baja, nunca se vuelve a subir.
Future<void> _bajarHasta(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 200, maxScrolls: 60);
  await jornadaDrenar(tester, vueltas: 3);
  expect(finder, findsWidgets, reason: 'aparece tras bajar la lista');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'R3-N2 · neto cero sin «−0», un solo botón de '
      'registrar y dinero intacto', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    final mes = hoyHabanaIso().substring(0, 7);
    final hoy = hoyHabanaIso();
    await tester.runAsync(() async {
      // Las personas de la foto salen de usuarios_apk: sin
      // esta semilla no hay tarjetas ni secciones de
      // adelantos que mirar.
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
              'telegram_id': _tidGabriel,
            },
          ]));
      // Base: un cliente pagó el mes (150 por entrenador).
      await LocalDb.instance.upsertMirror('pagos', 401, {
        'id': 401,
        'cliente_id': 20,
        'fecha': hoy,
        'monto': 2000,
        'metodo': 'efectivo',
        'telegram_user_id': _tidGabriel,
        'registrado_por': 'Gabriel',
      }, 1);
      await LocalDb.instance.upsertMirror('clientes', 20, {
        'id': 20,
        'nombre': 'Cliente De Prueba',
        'estado': 'activo',
        'cuenta_casa': 0,
      }, 1);
      // Gabriel: adelanto de 1000 y su reverso de −1000 en
      // el mismo mes — neto de adelantos 0 con 2 movimientos.
      await LocalDb.instance.upsertMirror('adelantos', 1, {
        'id': 1,
        'entrenador': 'gabriel',
        'entrenador_telegram_id': _tidGabriel,
        'monto': 1000,
        'fecha': hoy,
        'mes_nomina': mes,
        'metodo': 'efectivo',
      }, 2);
      await LocalDb.instance.upsertMirror('adelantos', 2, {
        'id': 2,
        'entrenador': 'gabriel',
        'entrenador_telegram_id': _tidGabriel,
        'monto': -1000,
        'fecha': hoy,
        'mes_nomina': mes,
        'metodo': 'efectivo',
        'reverso_de': 1,
      }, 3);
    });
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 1.45;
    addTearDown(tester.view.reset);
    addTearDown(
        tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const NominaScreen(),
    ));
    await jornadaEsperar(tester, find.text('NETO TOTAL DEL MES'));

    // Dinero intacto: el adelanto y su reverso se cancelan;
    // el neto total es la base de los dos entrenadores.
    expect(find.text('${fmtMonto(300)} CUP'), findsOneWidget,
        reason: 'neto total = 150 × 2; el adelanto anulado '
            'no descuenta');

    // 2 y 3 · Duany no tiene movimientos (su tarjeta va
    // primero): al desplegar su pliegue hay UNA sola acción
    // de registrar y la fila de vacío no desborda a 360 dp
    // con la letra a 1,45×.
    await _bajarHasta(tester, _tituloPliegue('Duany'));
    await tester.tap(_tituloPliegue('Duany'));
    await jornadaDrenar(tester, vueltas: 8);
    final duany = _pliegueAdelantos('Duany');
    expect(
        find.descendant(
            of: duany, matching: find.text('Sin adelantos este mes.')),
        findsOneWidget);
    expect(
        find.descendant(of: duany, matching: find.text('Registrar')),
        findsOneWidget,
        reason: 'una sola acción de registrar en el pliegue');
    expect(
        find.descendant(
            of: duany, matching: find.text('Registrar adelanto')),
        findsNothing,
        reason: 'fuera el botón duplicado del vacío');
    final excepciones = <String>[];
    var e = tester.takeException();
    while (e != null) {
      excepciones.add('$e');
      e = tester.takeException();
    }
    expect(
        excepciones.where((x) => x.contains('overflowed')).toList(),
        isEmpty,
        reason: 'sin desbordes en el pliegue vacío a 1,45×: '
            '$excepciones');

    // 1 · El subtítulo de Gabriel: «2 movimientos · 0 CUP»,
    // sin el «−0» fantasma en ninguna parte.
    await _bajarHasta(tester, _tituloPliegue('Gabriel'));
    expect(
        find.descendant(
            of: _pliegueAdelantos('Gabriel'),
            matching: find.text('2 movimientos · 0 CUP')),
        findsOneWidget);
    expect(find.textContaining('−0 CUP'), findsNothing);
  });
}
