/// P-GES-08: evidencia del contrato de carga honesta
/// (`lib/carga_honesta.dart`): transiciones del triestado,
/// blindaje de generación en try/catch/finally y conservación
/// del último dato bueno.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/carga_honesta.dart';
import 'package:ironbody_gym/ui/carga_honesta_widgets.dart';

void main() {
  final t0 = DateTime(2026, 12, 10, 9, 0);
  final t1 = DateTime(2026, 12, 10, 9, 5);
  final t2 = DateTime(2026, 12, 10, 9, 10);

  group('EstadoFuente: triestado sin null ambiguo', () {
    test('inicial: cargando, sin dato, NO verificada', () {
      final e = EstadoFuente<int>.cargando();
      expect(e.fase, FaseCarga.cargando);
      expect(e.valor, isNull);
      expect(e.tieneDato, isFalse);
      expect(e.verificada, isFalse);
      expect(e.conError, isFalse);
    });

    test('datos: verificada, con hora del dato', () {
      final e = EstadoFuente<int>.datos(7, verificadoEn: t0);
      expect(e.fase, FaseCarga.datos);
      expect(e.valor, 7);
      expect(e.horaDatoBueno, t0);
      expect(e.verificada, isTrue);
      expect(e.error, isNull);
    });

    test('la recarga (aCargando) conserva el último dato bueno', () {
      final e = EstadoFuente<int>.datos(7, verificadoEn: t0).aCargando();
      expect(e.fase, FaseCarga.cargando);
      expect(e.valor, 7);
      expect(e.horaDatoBueno, t0);
      // Conservado ≠ verificado: no habilita afirmaciones.
      expect(e.verificada, isFalse);
    });

    test('el error conserva el dato bueno y lleva SU hora', () {
      final e = EstadoFuente<int>.datos(7, verificadoEn: t0)
          .aError(StateError('red'), t1);
      expect(e.fase, FaseCarga.error);
      expect(e.valor, 7);
      expect(e.horaDatoBueno, t0);
      expect(e.horaError, t1);
      expect(e.error, isA<StateError>());
      expect(e.verificada, isFalse);
    });

    test('error sin dato previo: valor null pero fase error (no vacío)', () {
      final e = EstadoFuente<int>.error(StateError('red'), ocurridoEn: t1);
      expect(e.valor, isNull);
      expect(e.conError, isTrue);
      expect(e.horaError, t1);
    });
  });

  group('GuardiaGeneracion', () {
    test('nueva() supera a todas las anteriores', () {
      final g = GuardiaGeneracion();
      final a = g.nueva();
      final b = g.nueva();
      expect(g.vigente(a), isFalse);
      expect(g.vigente(b), isTrue);
      g.invalidar();
      expect(g.vigente(b), isFalse);
    });
  });

  group('CargadorFuente', () {
    test('éxito: estado datos con la hora del reloj inyectado', () async {
      final c = CargadorFuente<int>(reloj: () => t0);
      final aplicado = await c.cargar(() async => 42);
      expect(aplicado, isTrue);
      expect(c.estado.fase, FaseCarga.datos);
      expect(c.estado.valor, 42);
      expect(c.estado.horaDatoBueno, t0);
    });

    test('fallo tras un dato bueno: error SOBRE el dato, con su hora',
        () async {
      var ahora = t0;
      final c = CargadorFuente<int>(reloj: () => ahora);
      await c.cargar(() async => 42);
      ahora = t1;
      final aplicado = await c.cargar(() async => throw StateError('red'));
      expect(aplicado, isTrue);
      expect(c.estado.fase, FaseCarga.error);
      expect(c.estado.valor, 42); // el contenido bueno no se sustituye
      expect(c.estado.horaDatoBueno, t0);
      expect(c.estado.horaError, t1);
    });

    test('durante la recarga el estado conserva el dato bueno', () async {
      final c = CargadorFuente<int>(reloj: () => t0);
      await c.cargar(() async => 42);
      final lenta = Completer<int>();
      final futura = c.cargar(() => lenta.future);
      expect(c.estado.estaCargando, isTrue);
      expect(c.estado.valor, 42);
      lenta.complete(43);
      await futura;
      expect(c.estado.valor, 43);
    });

    test('generación superada: el dato tardío se descarta entero', () async {
      final c = CargadorFuente<int>(reloj: () => t2);
      final lenta = Completer<int>();
      final vieja = c.cargar(() => lenta.future);
      final nueva = await c.cargar(() async => 99);
      expect(nueva, isTrue);
      lenta.complete(1);
      expect(await vieja, isFalse);
      expect(c.estado.valor, 99);
      expect(c.estado.fase, FaseCarga.datos);
    });

    test('generación superada: el ERROR tardío (catch) se descarta', () async {
      final c = CargadorFuente<int>(reloj: () => t2);
      final lenta = Completer<int>();
      final vieja = c.cargar(() => lenta.future);
      await c.cargar(() async => 99);
      lenta.completeError(StateError('tarde'));
      expect(await vieja, isFalse);
      // El catch de la vieja no pintó su error sobre el dato nuevo.
      expect(c.estado.fase, FaseCarga.datos);
      expect(c.estado.valor, 99);
      expect(c.estado.horaError, isNull);
    });

    test('finally blindado: alTerminar de la superada NO corre; '
        'el de la vigente sí, también tras un fallo', () async {
      final c = CargadorFuente<int>(reloj: () => t2);
      var terminoVieja = false;
      var terminoNueva = false;
      final lenta = Completer<int>();
      final vieja = c.cargar(() => lenta.future,
          alTerminar: () => terminoVieja = true);
      await c.cargar(() async => throw StateError('red'),
          alTerminar: () => terminoNueva = true);
      expect(terminoNueva, isTrue); // finally de la vigente, tras catch
      lenta.complete(1);
      await vieja;
      expect(terminoVieja, isFalse); // finally de la superada, blindado
    });

    test('invalidar() descarta lo en vuelo y conserva el dato bueno',
        () async {
      final c = CargadorFuente<int>(reloj: () => t0);
      await c.cargar(() async => 42);
      final lenta = Completer<int>();
      final enVuelo = c.cargar(() => lenta.future);
      c.invalidar();
      expect(c.estado.estaCargando, isTrue);
      expect(c.estado.valor, 42);
      lenta.complete(7);
      expect(await enVuelo, isFalse);
      expect(c.estado.valor, 42);
    });
  });

  group('resumenCarga: afirmaciones solo con TODAS verificadas', () {
    EstadoFuente<int> datos() => EstadoFuente<int>.datos(1, verificadoEn: t0);

    test('todas en datos: puede afirmar «al día / todo cuadrado / sin casos»',
        () {
      final r = resumenCarga({'a': datos(), 'b': datos()});
      expect(r.total, 2);
      expect(r.verificadas, 2);
      expect(r.puedeAfirmarTodoBien, isTrue);
      expect(r.totalSiVerificado(() => 100), 100);
    });

    test('una cargando (aunque conserve dato) bloquea la afirmación y el total',
        () {
      var calculoInvocado = false;
      final r = resumenCarga({
        'a': datos(),
        'b': datos().aCargando(),
      });
      expect(r.puedeAfirmarTodoBien, isFalse);
      expect(r.fuentesPendientes, ['b']);
      expect(
          r.totalSiVerificado(() {
            calculoInvocado = true;
            return 100;
          }),
          isNull);
      expect(calculoInvocado, isFalse);
    });

    test('una en error bloquea y queda nombrada por fuente', () {
      final r = resumenCarga({
        'pagos': datos(),
        'cola': datos().aError(StateError('x'), t1),
      });
      expect(r.puedeAfirmarTodoBien, isFalse);
      expect(r.hayError, isTrue);
      expect(r.fuentesEnError, ['cola']);
    });

    test('conjunto vacío: NO puede afirmar nada', () {
      final r = resumenCarga({});
      expect(r.total, 0);
      expect(r.puedeAfirmarTodoBien, isFalse);
      expect(r.totalSiVerificado(() => 0), isNull);
    });
  });

  group('VistaFuente: el error se pinta SOBRE los datos', () {
    Widget envolver(EstadoFuente<int> e) => MaterialApp(
          home: Scaffold(
            body: VistaFuente<int>(
              estado: e,
              conDatos: (v) => Text('dato $v'),
              onReintentar: () {},
            ),
          ),
        );

    testWidgets('error con dato bueno: contenido Y banda con hora',
        (tester) async {
      final e = EstadoFuente<int>.datos(7, verificadoEn: t0)
          .aError(StateError('red'), t1);
      await tester.pumpWidget(envolver(e));
      expect(find.text('dato 7'), findsOneWidget);
      expect(find.textContaining('No se pudo actualizar'), findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
    });

    testWidgets('datos frescos: solo el contenido, sin banda', (tester) async {
      await tester
          .pumpWidget(envolver(EstadoFuente<int>.datos(7, verificadoEn: t0)));
      expect(find.text('dato 7'), findsOneWidget);
      expect(find.textContaining('No se pudo actualizar'), findsNothing);
    });

    testWidgets('error sin dato: EstadoError, nunca un vacío falso',
        (tester) async {
      await tester.pumpWidget(
          envolver(EstadoFuente<int>.error(StateError('red'), ocurridoEn: t1)));
      expect(find.text('dato 7'), findsNothing);
      expect(find.textContaining('No se pudo cargar'), findsOneWidget);
    });

    testWidgets('cargando sin dato: indicador de carga', (tester) async {
      await tester.pumpWidget(envolver(EstadoFuente<int>.cargando()));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });
  });
}
