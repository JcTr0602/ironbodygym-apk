// 1.48 (F3B-36): la bandeja «Por Decidir» se parte en
// dos bloques bajo el titular exacto de F2G-27 —
// «Para decidir ahora» (las fuentes que suman al
// titular) y «Solo para revisar» (las informativas:
// alertas de catálogo) —, cada sección solo si no está
// vacía y ambas de la misma foto de carga.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/por_decidir.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _bandeja({
  required int incidencias,
  required int catalogo,
  int vales = 0,
  int plus = 0,
  int comunidad = 0,
  int congelaciones = 0,
  List<Map<String, dynamic>> arqueos = const [],
}) {
  return MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: BandejaPorDecidir(
          incidencias: incidencias,
          onIr: (_) {},
          cargarRemotas: () async => ConteosRemotosPorDecidir(
              vales: vales, plus: plus, comunidad: comunidad),
          cargarCongelaciones: () async =>
              (ok: true, pendientes: congelaciones),
          cargarArqueos: () async => arqueos,
          cargarCatalogo: () async => catalogo,
        ),
      ),
    ),
  );
}

Future<void> _asentar(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('F3B-36 · guardas puras de bloque', () {
    test('decidir: vacío total no pinta bloque', () {
      expect(
          bloqueDecidirVisiblePorDecidir(
            arqueos: 0,
            arqueosOk: true,
            incidencias: 0,
            incidenciasSinVerificar: false,
            plus: 0,
            congelaciones: 0,
            congelacionesOk: true,
            vales: 0,
            comunidad: 0,
          ),
          isFalse);
    });

    test('decidir: sin verificar (null) no suma ni pinta', () {
      expect(
          bloqueDecidirVisiblePorDecidir(
            arqueos: 0,
            arqueosOk: true,
            incidencias: 0,
            incidenciasSinVerificar: false,
            plus: null,
            congelaciones: null,
            congelacionesOk: true,
            vales: null,
            comunidad: null,
          ),
          isFalse);
    });

    test('decidir: un error de lectura local sí pinta', () {
      expect(
          bloqueDecidirVisiblePorDecidir(
            arqueos: 0,
            arqueosOk: true,
            incidencias: 0,
            incidenciasSinVerificar: false,
            plus: 0,
            congelaciones: 0,
            congelacionesOk: false,
            vales: 0,
            comunidad: 0,
          ),
          isTrue);
    });

    test('revisar: solo catálogo con alertas o su error', () {
      expect(
          bloqueRevisarVisiblePorDecidir(
              alertasCatalogo: 0, catalogoOk: true),
          isFalse);
      expect(
          bloqueRevisarVisiblePorDecidir(
              alertasCatalogo: 2, catalogoOk: true),
          isTrue);
      expect(
          bloqueRevisarVisiblePorDecidir(
              alertasCatalogo: 0, catalogoOk: false),
          isTrue);
    });
  });

  testWidgets('con decisión y revisión: dos bloques, '
      'decidir arriba y catálogo bajo «Solo para revisar»',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_bandeja(incidencias: 2, catalogo: 3));
    await _asentar(tester);

    expect(find.text('Para decidir ahora'), findsOneWidget);
    expect(find.text('Solo para revisar'), findsOneWidget);
    expect(find.text('Incidencias de sincronización'), findsOneWidget);
    expect(find.text('Alertas de catálogo (stock o precio)'),
        findsOneWidget);
    // El titular de F2G-27 sigue mandando sobre los
    // bloques: 2 incidencias + 3 de catálogo = 5.
    expect(find.text('5 decisiones pendientes'), findsOneWidget);
    final yDecidir =
        tester.getTopLeft(find.text('Para decidir ahora')).dy;
    final yRevisar =
        tester.getTopLeft(find.text('Solo para revisar')).dy;
    final yCatalogo = tester
        .getTopLeft(find.text('Alertas de catálogo (stock o precio)'))
        .dy;
    expect(yDecidir, lessThan(yRevisar));
    expect(yRevisar, lessThan(yCatalogo));
    expect(tester.takeException(), isNull);
  });

  testWidgets('solo revisión: el bloque de decisión no nace',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_bandeja(incidencias: 0, catalogo: 4));
    await _asentar(tester);

    expect(find.text('Para decidir ahora'), findsNothing);
    expect(find.text('Solo para revisar'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('solo decisión: el bloque de revisión no nace',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_bandeja(incidencias: 1, catalogo: 0));
    await _asentar(tester);

    expect(find.text('Para decidir ahora'), findsOneWidget);
    expect(find.text('Solo para revisar'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
