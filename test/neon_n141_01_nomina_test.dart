/// Correcciones del pase Neon N141-01 (Gestión 1.41),
/// adjudicación ADJ_N141-01: 7/7 hallazgos CONFIRMADOS.
///
/// N141-01-01 (BLOQUEANTE): el Cierre guiado manda a la
/// Nómina del mes del cierre con «Ir a liquidar», pero la
/// pantalla pintaba TODO mes pasado en solo lectura por
/// puro calendario y escondía el botón «Liquidar nómina»:
/// un mes que cruzaba el día 1 sin liquidar (o liquidado
/// a medias) quedaba sin ninguna vía de liquidación en
/// la app. La regla nueva: solo lectura solo si el mes
/// pasado está cerrado de verdad (todos liquidados o
/// marcado cerrado en el Cierre guiado).
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/nomina.dart';

import 'package:ironbody_gym/ui/componentes.dart';

import 'jornada_ayudas.dart';

const _tidDuany = 969869611;
const _tidGabriel = 1403501391;

/// El mes anterior al en curso (el que el Cierre guiado
/// estaría cerrando hoy).
String _prefActual() => hoyHabanaIso().substring(0, 7);

String _prefAnterior() {
  final hoy = hoyHabanaIso();
  final d = DateTime(
      int.parse(hoy.substring(0, 4)), int.parse(hoy.substring(5, 7)) - 1);
  return '${d.year}-${d.month.toString().padLeft(2, '0')}';
}

void _viewportAlto(WidgetTester tester) {
  tester.view.physicalSize = const Size(420, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _semillaBase(WidgetTester tester, String pref) async {
  await tester.runAsync(() async {
    await LocalDb.instance.setMeta(
        'usuarios_apk',
        jsonEncode([
          {
            'id': 'duany',
            'username': 'duany',
            'nombre': 'Duany',
            'telegram_id': _tidDuany,
          },
          {
            'id': 'gabriel',
            'username': 'gabriel',
            'nombre': 'Gabriel',
            'telegram_id': _tidGabriel,
          },
        ]));
    await LocalDb.instance.upsertMirror('pagos', 501, {
      'id': 501,
      'cliente_id': 31,
      'fecha': '$pref-15',
      'monto': 2000,
      'metodo': 'efectivo',
      'telegram_user_id': _tidGabriel,
      'registrado_por': 'Gabriel',
      'periodo': 'mensual',
    }, 1);
  });
}

Future<void> _semillaLiquidada(
    WidgetTester tester, String pref, String ent, int tid) async {
  await tester.runAsync(() async {
    await LocalDb.instance.upsertMirrorTexto(
        'nomina_liquidada', '$pref|$ent', {
      'id': '$pref|$ent',
      'mes': pref,
      'entrenador': ent,
      'entrenador_telegram_id': tid,
    }, 10);
  });
}

Future<void> _montarNominaMes(WidgetTester tester, String pref) async {
  _viewportAlto(tester);
  await tester.pumpWidget(
      MaterialApp(home: NominaScreen(mesInicial: pref)));
  await jornadaDrenar(tester, vueltas: 14);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'N141-01-01a · mes pasado ABIERTO: «Liquidar nómina» '
      'vive en las dos tarjetas', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    final pref = _prefAnterior();
    await _semillaBase(tester, pref);
    await _montarNominaMes(tester, pref);
    await jornadaEsperar(tester, find.text('Liquidar nómina'));
    expect(find.text('Liquidar nómina'), findsNWidgets(2));
  });

  testWidgets(
      'N141-01-01b · mes pasado liquidado a MEDIAS: el '
      'botón vive solo en la tarjeta sin liquidar',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    final pref = _prefAnterior();
    await _semillaBase(tester, pref);
    await _semillaLiquidada(tester, pref, 'gabriel', _tidGabriel);
    await _montarNominaMes(tester, pref);
    await jornadaEsperar(tester, find.text('Liquidar nómina'));
    expect(find.text('Liquidar nómina'), findsOneWidget);
  });

  testWidgets(
      'N141-01-05 · mes a medias: «Agregar bono» solo en la '
      'tarjeta del NO liquidado (espejo de «Registrar»)',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    final pref = _prefAnterior();
    await _semillaBase(tester, pref);
    await _semillaLiquidada(tester, pref, 'duany', _tidDuany);
    await _montarNominaMes(tester, pref);
    await jornadaEsperar(tester, find.text('Liquidar nómina'));
    // Los bonos viven en el plegable «Movimientos y
    // ajustes» de cada tarjeta: se despliegan los dos.
    final plegables = find.text('Movimientos y ajustes');
    expect(plegables, findsNWidgets(2));
    for (var i = 0; i < 2; i++) {
      await tester.tap(plegables.at(i));
      await jornadaDrenar(tester, vueltas: 4);
    }
    // Una sola oferta de bono: la de Gabriel. La tarjeta
    // de Duany (liquidado) ya no la ofrece.
    expect(find.text('Agregar bono'), findsOneWidget);
  });

  testWidgets(
      'N141-01-01c · mes pasado TODO liquidado: sin botón '
      'y pie «Mes liquidado · solo lectura»', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    final pref = _prefAnterior();
    await _semillaBase(tester, pref);
    await _semillaLiquidada(tester, pref, 'duany', _tidDuany);
    await _semillaLiquidada(tester, pref, 'gabriel', _tidGabriel);
    await _montarNominaMes(tester, pref);
    await jornadaEsperar(
        tester, find.textContaining('Mes liquidado'));
    expect(find.text('Liquidar nómina'), findsNothing);
    expect(find.textContaining('Mes liquidado · solo lectura'),
        findsOneWidget);
  });

  testWidgets(
      'N141-01-02 · mes liquidado: el subtítulo de la banda '
      'sale de la FOTO (150), no de la tarifa viva (250)',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    final pref = _prefAnterior();
    await _semillaBase(tester, pref);
    await _semillaLiquidada(tester, pref, 'duany', _tidDuany);
    await _semillaLiquidada(tester, pref, 'gabriel', _tidGabriel);
    await tester.runAsync(() async {
      // La tarifa VIVA hoy es 250 (cambió el día 1); la
      // foto del mes quedó a 150, con base 3.000 (20 × 150).
      await LocalDb.instance.setConfigNegocio(
          'pago_entrenador_por_cliente', '250', 'test');
      for (final ent in ['duany', 'gabriel']) {
        await LocalDb.instance.upsertMirrorTexto(
            'nomina_liquidada_snapshot', '$pref|$ent', {
          'id': '$pref|$ent',
          'mes': pref,
          'entrenador': ent,
          'entrenador_telegram_id':
              ent == 'duany' ? _tidDuany : _tidGabriel,
          'base': 3000,
          'tarifa_por_cliente': 150,
          'bonos': 0,
          'comisiones': 0,
          'adelantos': 0,
          'deuda_entrante': 0,
          'neto': 3000,
        }, 11);
      }
    });
    await _montarNominaMes(tester, pref);
    await jornadaEsperar(tester, find.textContaining('pagados'));
    final subtitulos = tester
        .widgetList<Text>(find.textContaining('pagados'))
        .map((t) => t.data ?? '')
        .where((s) => s.startsWith('Base:'))
        .toList();
    expect(subtitulos, hasLength(1));
    expect(subtitulos.single, contains('20 pagados'));
    expect(subtitulos.single, contains('150'));
    expect(subtitulos.single, isNot(contains('250')));
  });

  testWidgets(
      'N141-01-07a · mirando el mes en curso, la puerta del '
      'cierre NOMBRA el mes anterior (el que cerraría)',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _semillaBase(tester, _prefActual());
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        const MaterialApp(home: NominaScreen()));
    await jornadaDrenar(tester, vueltas: 14);
    final nombrePrev = nombreMesDePref(_prefAnterior());
    final esperado = 'Cierre de mes guiado · '
        '${nombrePrev[0].toUpperCase()}${nombrePrev.substring(1)}';
    await tester.scrollUntilVisible(
        find.text(esperado), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.text(esperado), findsOneWidget);
  });

  testWidgets(
      'N141-01-07b · mirando el propio mes del cierre, el '
      'rótulo queda genérico', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    final pref = _prefAnterior();
    await _semillaBase(tester, pref);
    await _montarNominaMes(tester, pref);
    await tester.scrollUntilVisible(
        find.text('Cierre de mes guiado'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Cierre de mes guiado'), findsOneWidget);
  });

  testWidgets(
      'N141-01-01d · mes pasado MARCADO CERRADO en el '
      'Cierre guiado (sin liquidar): sin botón',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    final pref = _prefAnterior();
    await _semillaBase(tester, pref);
    await tester.runAsync(() async {
      await LocalDb.instance.setMeta(
          'cierre_mes_$pref',
          jsonEncode({'cerradoEn': '${hoyHabanaIso()}T00:05:00.000'}));
    });
    await _montarNominaMes(tester, pref);
    await jornadaEsperar(tester, find.textContaining('NETO TOTAL'));
    expect(find.text('Liquidar nómina'), findsNothing);
  });
}
