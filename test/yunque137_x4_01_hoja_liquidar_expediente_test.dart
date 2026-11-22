/// Y4 · X4-01 (MEDIA, E-17): la hoja ÚNICA de «Liquidar
/// Arqueo» prometía «se abre el expediente de diferencia»
/// al liquidar parcial, pero su costura CrearLiquidacionFn
/// no declaraba `abrirExpediente` y la llamada usaba el
/// default `false`: el expediente nunca nacía por esta
/// puerta. Además el texto equiparaba el resto parcial con
/// «diferencia», cuando por 137-09 ese resto es ARRASTRE.
///
/// Lo que se fija:
/// - Con parcial, la hoja dice «arrastre» (no promete
///   expediente) y ofrece la MISMA pregunta de la puerta
///   vieja (arqueo.dart): casilla «Abrir expediente por
///   esta diferencia» + explicación opcional.
/// - Si el dueño marca la casilla, la costura recibe
///   abrirExpediente=true (y la explicación); si no la
///   marca, recibe false.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/hoja_liquidar_arqueo.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Falsas {
  int llamadasCrear = 0;
  bool? abrirExpediente;
  String? explicacion;
  double? entregadoCrear;

  Future<({double cup, double usd})> pendienteArqueo(int tid) async =>
      (cup: 2000.0, usd: 0.0);

  // 1.39 (Argón H-07): la costura lee el delta POR MONEDA.
  Future<double> pendienteDeltaC1(int tid, String moneda) async =>
      0.0;

  Future<Map<String, List<int>>> idsPendiente(
          int tid, String moneda) async =>
      {
        'pagos': [1, 2]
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
  }) async {
    llamadasCrear++;
    entregadoCrear = montoEntregado;
    this.abrirExpediente = abrirExpediente;
    explicacion = explicacionExpediente;
    return 'liq-falsa-1';
  }

  Future<String> registrar({
    required int entrenadorTelegramId,
    required double montoEntregado,
    required int autorDuenoId,
    // Recogida sin pendiente (campo 2026-11-20): la
    // costura declara la marca anticipada; esta falsa la
    // acepta y no la usa (su cableado lo fija el test de
    // la recogida sin pendiente).
    bool permitirAnticipada = false,
    // 1.39 (Argón H-07): la costura declara la moneda;
    // esta falsa la acepta y no la usa.
    String moneda = 'CUP',
  }) async =>
      'uuid-entrega-falsa';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'http://127.0.0.1:9', publishableKey: 'dummy');
  });

  Future<void> abrirHoja(WidgetTester tester, _Falsas f) async {
    // Alto amplio: la hoja lleva pad + casilla del
    // expediente y el pie (deslizar) es fijo — a 800 dp la
    // casilla queda bajo el pie y el toque no la alcanza.
    tester.view.physicalSize = const Size(420, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: FilledButton(
              onPressed: () => mostrarHojaLiquidarArqueo(
                ctx,
                telegramId: 111,
                nombre: 'Entrenador',
                pendienteArqueoFn: f.pendienteArqueo,
                pendienteDeltaC1Fn: f.pendienteDeltaC1,
                idsPendienteArqueoFn: f.idsPendiente,
                crearLiquidacionFn: f.crear,
                registrarEntregaFn: f.registrar,
              ),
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

  /// Deja el contado en 1500 (parcial sobre esperado 2000).
  Future<void> teclearParcial(WidgetTester tester) async {
    await tester.ensureVisible(find.byKey(const ValueKey('pad-C')));
    await tester.tap(find.byKey(const ValueKey('pad-C')));
    await tester.pump();
    for (final t in ['1', '5', '0', '0']) {
      await tester.tap(find.byKey(ValueKey('pad-$t')));
      await tester.pump();
    }
  }

  Future<void> deslizar(WidgetTester tester) async {
    await tester.ensureVisible(
        find.byKey(const ValueKey('deslizar-pulgar')));
    await tester.pump();
    await tester.drag(find.byKey(const ValueKey('deslizar-pulgar')),
        const Offset(500, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  testWidgets(
      'parcial = arrastre: no se promete expediente y la '
      'pregunta de la puerta vieja está presente',
      (tester) async {
    final f = _Falsas();
    await abrirHoja(tester, f);
    await teclearParcial(tester);
    // El texto ya NO equipara arrastre con diferencia ni
    // promete un expediente que no nace solo.
    expect(find.textContaining('se abre el expediente'),
        findsNothing,
        reason: 'X4-01: la hoja prometía un expediente que '
            'su costura nunca abría');
    expect(find.textContaining('arrastre'), findsWidgets,
        reason: 'X4-01/137-09: el resto parcial es arrastre');
    expect(find.text('Abrir expediente por esta diferencia'),
        findsOneWidget,
        reason: 'X4-01: la misma pregunta de arqueo.dart');
  });

  testWidgets(
      'con la casilla marcada, la costura recibe '
      'abrirExpediente=true y la explicación', (tester) async {
    final f = _Falsas();
    await abrirHoja(tester, f);
    await teclearParcial(tester);
    // La casilla vive bajo el pad en el viewport desplazable
    // de la hoja y el toque del arnés no la alcanza (queda
    // fuera del área visible del scroll): se activa por su
    // propio onChanged, que es el cable que se está fijando
    // (la presencia pintada la afirma el test anterior).
    final casilla = tester.widget<Checkbox>(find.byType(Checkbox));
    casilla.onChanged!(true);
    await tester.pump();
    await tester.ensureVisible(find.byType(TextField).last);
    await tester.enterText(
        find.byType(TextField).last, 'Faltó vuelto del lunes');
    await tester.pump();
    await deslizar(tester);
    expect(f.llamadasCrear, 1);
    expect(f.entregadoCrear, 1500);
    expect(f.abrirExpediente, isTrue,
        reason: 'X4-01: la marca debe viajar por la costura');
    expect(f.explicacion, 'Faltó vuelto del lunes');
  });

  testWidgets(
      'sin marcar la casilla, la liquidación parcial va '
      'sin expediente (arrastre normal)', (tester) async {
    final f = _Falsas();
    await abrirHoja(tester, f);
    await teclearParcial(tester);
    await deslizar(tester);
    expect(f.llamadasCrear, 1);
    expect(f.abrirExpediente, isFalse,
        reason: 'arrastre normal: no nace expediente');
  });
}
