/// 1.39 (Argón M1) — cazadores de la bandeja «Por
/// Decidir»:
///
/// · M1-02: la bandeja vive anclada con GlobalKey y solo
///   cargaba en initState: tras un pull-to-refresh, una
///   sync o el regreso de una pantalla, sus conteos
///   quedaban con la foto del arranque. El canal nuevo
///   es el refrescoTick de Home: al subir, la bandeja
///   relee sus locales y refresca las remotas.
/// · M1-03b: si Home no pudo leer las incidencias, la
///   bandeja lo dice con su línea de error local (la
///   cifra que enseña es la última buena).
/// · M1-03e: el titular «Todo al día» exige también que
///   las lecturas LOCALES hayan leído y cuenta los
///   arqueos como decisiones pendientes.
/// · M1-09: la línea de «sin conexión» no parpadea
///   durante la primera verificación remota en curso.
///
/// Sin BD: cargadores inyectados (patrón de
/// principal_nueva_139_bandeja_test).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/por_decidir.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _verificadasCero = ConteosRemotosPorDecidir(
    vales: 0, plus: 0, comunidad: 0);

Widget _arbol(BandejaPorDecidir bandeja) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: bandeja),
      ),
    );

BandejaPorDecidir _bandeja({
  int incidencias = 0,
  int refrescoTick = 0,
  bool incidenciasSinVerificar = false,
  Future<ConteosRemotosPorDecidir> Function()? cargarRemotas,
  Future<({bool ok, int pendientes})> Function()?
      cargarCongelaciones,
  Future<List<Map<String, dynamic>>> Function()? cargarArqueos,
  Future<int> Function()? cargarCatalogo,
}) =>
    BandejaPorDecidir(
      incidencias: incidencias,
      onIr: (_) {},
      refrescoTick: refrescoTick,
      incidenciasSinVerificar: incidenciasSinVerificar,
      cargarRemotas: cargarRemotas ?? () async => _verificadasCero,
      cargarCongelaciones:
          cargarCongelaciones ?? () async => (ok: true, pendientes: 0),
      cargarArqueos: cargarArqueos ?? () async => [],
      cargarCatalogo: cargarCatalogo ?? () async => 0,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('M1-03e · titularPorDecidir escucha locales y arqueos', () {
    test('con todo verificado en cero: «Todo al día» (compat)', () {
      final t = titularPorDecidir(
        locales: 0,
        remotasEfectivas: _verificadasCero,
        remotasVerificadasAhora: true,
        // 20×20 T3 · S01-223: las fuentes se declaran
        // explícitas (ya no hay defaults que regalen el
        // «Todo al día»).
        localesOk: true,
        incidenciasVerificadas: true,
        arqueos: 0,
      );
      expect(t.todoAlDia, isTrue);
      expect(t.titular, contains('Todo al día'));
    });

    test('una lectura local fallida rompe el «Todo al día»', () {
      final t = titularPorDecidir(
        locales: 0,
        remotasEfectivas: _verificadasCero,
        remotasVerificadasAhora: true,
        localesOk: false,
        incidenciasVerificadas: true,
        arqueos: 0,
      );
      expect(t.todoAlDia, isFalse,
          reason: 'en la base la función ni recibía el '
              'estado local: afirmaba «Todo al día» con '
              'una lectura local fallida entrando como 0');
      expect(t.titular, isNot(contains('Todo al día')));
    });

    test('los arqueos cuentan como decisiones pendientes', () {
      final t = titularPorDecidir(
        locales: 0,
        remotasEfectivas: _verificadasCero,
        remotasVerificadasAhora: true,
        localesOk: true,
        incidenciasVerificadas: true,
        arqueos: 2,
      );
      expect(t.todoAlDia, isFalse);
      expect(t.titular, contains('2 decisiones pendientes'),
          reason: 'en la base los arqueos nunca sumaban '
              'al titular');
    });
  });

  testWidgets(
      'M1-02: al subir el refrescoTick la bandeja relee '
      'locales y remotas', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    var nRemotas = 0, nCong = 0, nArq = 0, nCat = 0;
    BandejaPorDecidir b(int tick) => _bandeja(
          refrescoTick: tick,
          cargarRemotas: () async {
            nRemotas++;
            return _verificadasCero;
          },
          cargarCongelaciones: () async {
            nCong++;
            return (ok: true, pendientes: 0);
          },
          cargarArqueos: () async {
            nArq++;
            return [];
          },
          cargarCatalogo: () async {
            nCat++;
            return 0;
          },
        );
    await tester.pumpWidget(_arbol(b(0)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(nRemotas, 1);
    expect(nCong, 1);
    expect(nArq, 1);
    expect(nCat, 1);

    // La orden de recarga de Home (fin de una carga
    // buena): la bandeja relee TODO sin recrearse.
    await tester.pumpWidget(_arbol(b(1)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(nRemotas, 2,
        reason: 'sin el canal, la bandeja se quedaba con '
            'la foto del arranque toda la sesión');
    expect(nCong, 2);
    expect(nArq, 2);
    expect(nCat, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'M1-09: durante la primera verificación remota la '
      'línea de «sin conexión» NO se pinta; aterrizada '
      'sin verificar, aparece', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final completer = Completer<ConteosRemotosPorDecidir>();
    await tester.pumpWidget(_arbol(_bandeja(
      cargarRemotas: () => completer.future,
    )));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Bandejas sin verificar — sin conexión'),
        findsNothing,
        reason: 'en la base la línea se pintaba desde el '
            'primer frame: parpadeo de «sin conexión» en '
            'cada arranque frío con conexión');
    // La verificación aterriza sin verificar nada: la
    // línea vuelve (la bandeja no calla el problema).
    completer.complete(const ConteosRemotosPorDecidir());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Bandejas sin verificar — sin conexión'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'M1-03b: con incidenciasSinVerificar la bandeja '
      'dice que no pudo leer el espejo local',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_arbol(_bandeja(
      incidencias: 3,
      incidenciasSinVerificar: true,
    )));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
        find.text('Incidencias: no se pudo leer el espejo local.'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'M1-03b (control): lectura buena, sin línea de error',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_arbol(_bandeja(incidencias: 3)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
        find.text('Incidencias: no se pudo leer el espejo local.'),
        findsNothing);
    expect(tester.takeException(), isNull);
  });
}
