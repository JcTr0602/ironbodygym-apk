/// Argón M3B (Servicios: arqueo y recogidas) — cazadores de
/// las correcciones adjudicadas de la 1.39:
///
/// - M3B-01 (BLOQUEANTE): el neto y el exceso restan los
///   adelantos de gaveta. Ejemplo adjudicado: cobra 3.000
///   con 1.000 de adelanto → neto 2.000; con recogida de
///   2.500 encima → exceso visible 500 y neto 0.
/// - M3B-02: el neto USD suma el arrastre USD (80 de lista
///   + 50 de arrastre = 130, no 80) y la reconstrucción
///   optimista conserva las tarjetas sintéticas USD y las
///   de solo-exceso/solo-historial.
/// - M3B-03: la HojaLiquidarArqueo enseña la cifra ACTUAL
///   de «Recogido sin aplicar» del entrenador (costura).
/// - M3B-04: la Casa se excluye con el predicado tolerante
///   (bool/texto) en la agregación del historial de caja —
///   el cast numérico reventaba con un `casa` bool.
/// - M3B-06: con error de carga, la hoja de arqueo NO
///   pinta el deslizador de liquidar.
/// - M3B-07: la porción del arqueo se calcula por moneda.
/// - M3B-09: el resumen semanal usa el formato de la casa
///   (miles con punto, decimales con coma).
/// - M3B-11: porLiquidacion() aplica TAMBIÉN el overlay
///   de resolver (vía todas()): un expediente resuelto en
///   este teléfono no sigue «abierta» en el mapa.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/diferencias_caja.dart';
import 'package:ironbody_gym/estadisticas_servicios.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/models/pendiente.dart';
import 'package:ironbody_gym/ui/arqueo.dart';
import 'package:ironbody_gym/ui/historial_caja.dart';
import 'package:ironbody_gym/ui/hoja_liquidar_arqueo.dart';
import 'package:ironbody_gym/ui/pendiente.dart';
import 'package:ironbody_gym/ui/recogida.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// ---------------------------------------------------------------------------
// Falsas de la hoja «Liquidar Arqueo» (patrón de
// recogida_sin_pendiente_test).
// ---------------------------------------------------------------------------

class _FalsasM3B {
  final double arqueoCup;
  final bool fallaArqueo;
  final ({double cup, double usd}) sinAplicar;
  _FalsasM3B({
    this.arqueoCup = 2000,
    this.fallaArqueo = false,
    this.sinAplicar = (cup: 700.0, usd: 0.0),
  });

  Future<({double cup, double usd})> pendienteArqueo(int tid) async {
    if (fallaArqueo) throw StateError('fallo de mentira');
    return (cup: arqueoCup, usd: 0.0);
  }

  Future<double> pendienteDeltaC1(int tid, String moneda) async => 0;

  Future<Map<String, List<int>>> idsPendiente(
          int tid, String moneda) async =>
      {
        'pagos': [1]
      };

  Future<String> crear({
    required int entrenadorTelegramId,
    required String entrenadorNombre,
    required double montoEsperado,
    required double montoEntregado,
    required Map<String, List<int>> opIds,
    required String moneda,
    String? nota,
    bool abrirExpediente = false,
    String? explicacionExpediente,
  }) async =>
      'liq-falsa-1';

  Future<String> registrar({
    required int entrenadorTelegramId,
    required double montoEntregado,
    required int autorDuenoId,
    bool permitirAnticipada = false,
    String moneda = 'CUP',
  }) async =>
      'uuid-entrega-falsa';

  Future<({double cup, double usd})> recogidoSinAplicar(
          int tid) async =>
      sinAplicar;
}

Future<void> _prepararBd() async {
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  await LocalDb.resetParaTest();
  for (final sufijo in ['', '-wal', '-shm']) {
    try {
      await File('$dbPath$sufijo').delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
  });

  group('M3B-01 · neto y exceso con adelantos (puros)', () {
    test('cobra 3.000 con 1.000 de adelanto → neto 2.000', () {
      expect(
        netoPendienteEntrenador(
          listado: 3000,
          arrastre: 0,
          contribucion: 0,
          exceso: 0,
          adelantos: 1000,
        ),
        2000,
      );
    });

    test('con recogida de 2.500: exceso visible 500 y neto 0', () {
      final exceso = excesoRecogidoSinAplicar(
        contribucionLibro: 2500,
        listadoCup: 3000,
        arrastreCup: 0,
        adelantos: 1000,
      );
      expect(exceso, 500);
      expect(
        netoPendienteEntrenador(
          listado: 3000,
          arrastre: 0,
          contribucion: 2500,
          exceso: exceso,
          adelantos: 1000,
        ),
        0,
      );
    });

    test('sin adelantos (defecto), las fórmulas de siempre', () {
      expect(
        netoPendienteEntrenador(
          listado: 3000,
          arrastre: 0,
          contribucion: 0,
          exceso: 0,
        ),
        3000,
      );
      expect(
        excesoRecogidoSinAplicar(
          contribucionLibro: 2500,
          listadoCup: 3000,
          arrastreCup: 0,
        ),
        0,
      );
    });

    test('el exceso no nace si la recogida no cubre la base neta',
        () {
      // Base neta 3.000 − 1.000 = 2.000; recogida 1.500 < base.
      expect(
        excesoRecogidoSinAplicar(
          contribucionLibro: 1500,
          listadoCup: 3000,
          arrastreCup: 0,
          adelantos: 1000,
        ),
        0,
      );
    });
  });

  group('M3B-02 · arrastre USD y reconstrucción (puros)', () {
    test('neto USD = listado + arrastre USD (80 + 50 = 130)', () {
      expect(
        netoPendienteEntrenador(
          listado: 80,
          arrastre: 50,
          contribucion: 0,
          exceso: 0,
        ),
        130,
      );
    });

    test('reconstruir conserva la sintética de solo arrastre USD',
        () {
      final lista = reconstruirEntrenadores(
        const [],
        const {},
        arrastresUsd: const {'111': 50},
      );
      expect(
          lista.map((e) => e.trainerTelegramId), contains('111'));
    });

    test('reconstruir conserva solo-exceso y solo-historial', () {
      final lista = reconstruirEntrenadores(
        const [],
        const {},
        conservar: const {'222', '333'},
      );
      expect(lista.map((e) => e.trainerTelegramId),
          containsAll(['222', '333']));
    });

    test('sin extras, la reconstrucción de siempre', () {
      expect(reconstruirEntrenadores(const [], const {}), isEmpty);
    });
  });

  group('M3B-04 · Casa tolerante en el historial de caja', () {
    Map<String, dynamic> ventaServicio(dynamic casa) => {
          'casa': casa,
          'metodo': 'efectivo',
          'fecha': '2026-11-20',
          'hora': '08:15',
          'registrado_por': 111,
          'responsable_efectivo_id': null,
          'reverso_de': null,
          'precio_unitario': 600,
          'cantidad': 1,
        };

    ({Map<String, double> cup, Map<String, double> usd}) agrupar(
        List<Map<String, dynamic>> ventas) {
      final keys = clavesDeCierres([
        {'fecha': '2026-11-20', 'turno': 'manana', 'telegram_id': 111},
      ]);
      return agruparCobradosPorFranja(
        paresDia: keys.paresDia,
        claves: keys.claves,
        primerTurno: keys.primerTurno,
        pagos: const [],
        diarios: const [],
        ventasCup: const [],
        ventasUsd: const [],
        ventasServicio: ventas,
      );
    }

    test('casa bool true: excluida (el cast numérico reventaba)',
        () {
      expect(agrupar([ventaServicio(true)]).cup, isEmpty);
    });

    test("casa texto '1': excluida", () {
      expect(agrupar([ventaServicio('1')]).cup, isEmpty);
    });

    test('casa 0: suma en su franja (control)', () {
      expect(agrupar([ventaServicio(0)]).cup,
          {'2026-11-20|manana|111': 600.0});
    });
  });

  group('M3B-07 · porción del arqueo por moneda (puro)', () {
    test('solo USD: pesa en USD, no diluido en el total mixto',
        () {
      expect(
        porcionArqueo(cup: 0, usd: 50, totalCup: 1000, totalUsd: 100),
        0.5,
      );
    });

    test('solo CUP: pesa en CUP', () {
      expect(
        porcionArqueo(
            cup: 250, usd: 0, totalCup: 1000, totalUsd: 100),
        0.25,
      );
    });

    test('totales en cero: porción 0', () {
      expect(
        porcionArqueo(cup: 0, usd: 0, totalCup: 0, totalUsd: 0),
        0,
      );
    });
  });

  group('M3B-09 · resumen semanal en formato de la casa', () {
    test('miles con punto y decimales con coma', () {
      final txt = textoResumenSemanal(
        lunes: '2026-11-16',
        domingo: '2026-11-22',
        dosis: 40,
        pomosSueltos: 2,
        ingresos: 20800,
        comisiones: 1133.33,
      );
      expect(txt, contains('Ingresos: 20.800 CUP'));
      expect(txt, contains('Comisiones: 1.133,33 CUP'));
    });
  });

  group('M3B-11 · porLiquidacion con overlay de resolver', () {
    test('expediente resuelto en cola no sigue «abierta» en el mapa',
        () async {
      await _prepararBd();
      await LocalDb.instance.upsertMirrorTexto(
          'diferencias_caja',
          'e-m3b',
          {
            'id': 'e-m3b',
            'liquidacion_id': 'liq-m3b',
            'entrenador_telegram_id': 111,
            'entrenador_nombre': 'Gabriel',
            'moneda': 'CUP',
            'monto': 200,
            'fecha': '2026-11-20',
            'estado': 'abierta',
          },
          1);
      final svc = DiferenciasCajaService.instance;
      await svc.resolver(expedienteId: 'e-m3b', resolucion: 'vuelto');
      final mapa = await svc.porLiquidacion();
      expect(mapa['liq-m3b'], isNotNull);
      expect(mapa['liq-m3b']!['estado'], 'resuelta');
      // Y la bandeja (todas) dice lo mismo: una sola fuente.
      final todas = await svc.todas();
      expect(
          todas.firstWhere((r) => r['id'] == 'e-m3b')['estado'],
          'resuelta');
    });
  });

  group('M3B-03/06 · HojaLiquidarArqueo', () {
    Future<void> abrirHoja(
        WidgetTester tester, _FalsasM3B f) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: FilledButton(
                onPressed: () async {
                  await mostrarHojaLiquidarArqueo(
                    ctx,
                    telegramId: 111,
                    nombre: 'Entrenador',
                    pendienteArqueoFn: f.pendienteArqueo,
                    pendienteDeltaC1Fn: f.pendienteDeltaC1,
                    idsPendienteArqueoFn: f.idsPendiente,
                    crearLiquidacionFn: f.crear,
                    registrarEntregaFn: f.registrar,
                    recogidoSinAplicarFn: f.recogidoSinAplicar,
                  );
                },
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('abrir'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
    }

    testWidgets(
        'M3B-03: la hoja enseña la cifra actual de «Recogido '
        'sin aplicar»', (tester) async {
      await abrirHoja(tester, _FalsasM3B());
      expect(
          find.textContaining(
              'Recogido sin aplicar ahora mismo: 700 CUP'),
          findsOneWidget);
    });

    testWidgets(
        'M3B-06: con error de carga no nace el deslizador',
        (tester) async {
      await abrirHoja(tester, _FalsasM3B(fallaArqueo: true));
      expect(find.text('No se pudo cargar el arqueo'),
          findsOneWidget);
      expect(find.byType(DeslizarConfirmar), findsNothing);
    });
  });
}
