/// DIN-A-01 (pata C1) + DIN-A-07 + DIN-A-08 (1.48) — la
/// hoja de Liquidar Arqueo:
///
/// - A-01: con el libro C1 solo en USD (CUP 0, USD > 0),
///   el selector del modo C1 abre en USD, como el de
///   cierre ya hacía.
/// - A-07: con un registro EN CURSO (la op aún no
///   vuelve), la hoja no se descarta por la barrera; al
///   completarse la operación, el resultado se entrega
///   (la hoja se cierra CON él, no con null).
/// - A-08: si al deslizar el pendiente cambió, la vía de
///   aborto recarga la hoja y el conteo tecleado se
///   CONSERVA (antes la recarga lo sobrescribía con el
///   esperado nuevo, en silencio).
///
/// Arnés: el de yunque_132_o2f1 (costuras inyectadas de la
/// hoja; sin BD: las lecturas reales no se tocan).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/hoja_liquidar_arqueo.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Falsas {
  int llamadasArqueo = 0;
  int llamadasCrear = 0;
  Completer<String>? completerRegistrar;

  /// Guión del arqueo: la 1ª lectura (carga) y las
  /// siguientes (reverificación/recarga) pueden diferir.
  ({double cup, double usd}) arqueoCarga = (cup: 0, usd: 0);
  ({double cup, double usd})? arqueoDespues;

  double deltaCup = 0;
  double deltaUsd = 0;

  Future<({double cup, double usd})> pendienteArqueo(int tid) async {
    llamadasArqueo++;
    if (llamadasArqueo > 1 && arqueoDespues != null) {
      return arqueoDespues!;
    }
    return arqueoCarga;
  }

  Future<double> pendienteDeltaC1(int tid, String moneda) async =>
      moneda == 'USD' ? deltaUsd : deltaCup;

  Future<Map<String, List<int>>> idsPendiente(
          int tid, String moneda) async =>
      const {};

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
  }) async {
    llamadasCrear++;
    return 'liq-falsa-1';
  }

  Future<String> registrar({
    required int entrenadorTelegramId,
    required double montoEntregado,
    required int autorDuenoId,
    bool permitirAnticipada = false,
    String moneda = 'CUP',
  }) {
    completerRegistrar = Completer<String>();
    return completerRegistrar!.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'http://127.0.0.1:9', publishableKey: 'dummy');
  });

  Future<void> abrirHoja(WidgetTester tester, _Falsas f,
      List<ResultadoHojaArqueo?> caja) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: FilledButton(
              onPressed: () async {
                caja[0] = await mostrarHojaLiquidarArqueo(
                  ctx,
                  telegramId: 111,
                  nombre: 'Entrenador',
                  pendienteArqueoFn: f.pendienteArqueo,
                  pendienteDeltaC1Fn: f.pendienteDeltaC1,
                  idsPendienteArqueoFn: f.idsPendiente,
                  crearLiquidacionFn: f.crear,
                  registrarEntregaFn: f.registrar,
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
  }

  Future<void> deslizar(WidgetTester tester) async {
    await tester.drag(find.byKey(const ValueKey('deslizar-pulgar')),
        const Offset(500, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  testWidgets(
      'DIN-A-01: el modo C1 abre en USD si el libro CUP es 0 '
      'y el USD positivo', (tester) async {
    final f = _Falsas()
      ..arqueoCarga = (cup: 0, usd: 0)
      ..deltaCup = 0
      ..deltaUsd = 25;
    final caja = <ResultadoHojaArqueo?>[null];
    await abrirHoja(tester, f, caja);
    // La hoja abre en modo C1 (arqueo en cero) y su
    // selector quedó autoajustado a USD: el pendiente que
    // enseña es el del libro USD.
    expect(find.textContaining('25 USD'), findsWidgets);
    expect(find.textContaining('Pendiente en el libro de entregas'),
        findsOneWidget);
    // Drenar el temporizador de flush de AppLog (3 s) antes
    // de disponer el árbol: la lectura sin-aplicar sin BD
    // registra error y su flush quedaba pendiente al cierre.
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets(
      'DIN-A-07: con el registro en curso la barrera no '
      'descarta la hoja y el resultado se entrega al '
      'completar', (tester) async {
    final f = _Falsas()
      ..arqueoCarga = (cup: 0, usd: 0)
      ..deltaCup = 100;
    final caja = <ResultadoHojaArqueo?>[null];
    await abrirHoja(tester, f, caja);
    // 20×20 T5 · S06-38: el contado ya NO nace sembrado —
    // el dueño lo teclea en el pad (100, el delta del libro).
    await tester.ensureVisible(find.byKey(const ValueKey('pad-1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pad-1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pad-0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pad-0')));
    await tester.pump();
    await deslizar(tester);
    // La op quedó EN CURSO (el completer no se resolvió).
    expect(f.completerRegistrar, isNotNull);
    expect(f.completerRegistrar!.isCompleted, isFalse);
    // Gesto de descarte por barrera: la hoja sigue viva.
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Liquidar Arqueo'), findsOneWidget);
    // Al completar la operación, la hoja se cierra CON el
    // resultado (no con el null de «cerró sin liquidar»).
    f.completerRegistrar!.complete('uuid-entrega-1');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(caja[0], isNotNull);
    expect(caja[0]!.modo, ModoHojaArqueo.entregaC1);
    expect(caja[0]!.entregaUuid, 'uuid-entrega-1');
    expect(find.textContaining('Liquidar Arqueo'), findsNothing);
    // Drenar el flush de AppLog antes del cierre (ver A-01).
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets(
      'DIN-A-08: la recarga tras «el pendiente cambió» '
      'conserva el conteo tecleado', (tester) async {
    final f = _Falsas()
      ..arqueoCarga = (cup: 100, usd: 0)
      ..arqueoDespues = (cup: 80, usd: 0);
    final caja = <ResultadoHojaArqueo?>[null];
    await abrirHoja(tester, f, caja);
    // Carga inicial: esperado 100 y el conteo VACÍO
    // (20×20 T5 · S06-38: nunca sembrar el total como
    // contado — antes nacía sembrado en 100).
    expect(find.text('— CUP'), findsWidgets);
    // El dueño cuenta y teclea 100 en el pad (con pump
    // entre teclas: el pad compone sobre el valor vigente).
    await tester.ensureVisible(find.byKey(const ValueKey('pad-1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pad-1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pad-0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pad-0')));
    await tester.pump();
    expect(find.text('100 CUP'), findsWidgets);
    await deslizar(tester);
    await tester.pumpAndSettle();
    // La reverificación vio 80: no se encoló nada, la hoja
    // se recargó con el esperado nuevo…
    expect(f.llamadasCrear, 0);
    expect(find.textContaining('El pendiente cambió'), findsOneWidget);
    expect(find.textContaining('Pendiente confirmado: 80 CUP'),
        findsOneWidget);
    // …pero el conteo del dueño (100) NO fue sobrescrito
    // por el esperado nuevo: sigue en pantalla.
    expect(find.text('100 CUP'), findsWidgets);
    // Drenar el flush de AppLog antes del cierre (ver A-01).
    await tester.pump(const Duration(seconds: 4));
  });
}
