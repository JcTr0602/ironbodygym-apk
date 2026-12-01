/// 1.41 (pieza 11): la cabecera de Tienda/Suplementos
/// ocupaba media pantalla antes del primer producto
/// (campo de Jc, 2026-11-30): barra del pilar, conmutador
/// Servicios/Suplementos, pastilla «Hay cambios nuevos»,
/// fila «+ Nuevo» y fila de contador/vista.
///
/// La pieza, sobre la vista EMBEBIDA (la del pilar):
/// - la pastilla de sync SALE del contenido (la sync la
///   dice el marco, una sola vez): embebida no pinta
///   ningún SyncBanner; en suelto el banner se queda;
/// - «+ Nuevo», el contador y el conmutador de vista
///   comparten UNA sola fila fina (mismo eje vertical),
///   y el contador se pinta UNA vez, no dos.
///
/// N141-06-01: en embebida «Nuevo» va solo icono (con
/// tooltip) y el conmutador va compacto — con la etiqueta
/// y la densidad de siempre, los controles fijos dejaban
/// el contador a 0,0 dp de ancho en un teléfono de
/// 360 dp (invisible), cosa que el viewport por defecto
/// del arnés (800×600) no veía. Los dos últimos tests
/// fijan 360×800 y exigen contador legible (> 40 dp) a
/// escala 1,0 y 1,3.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/suplementos.dart';
import 'package:ironbody_gym/ui/widgets.dart';

import 'jornada_ayudas.dart';

Future<void> _sembrar(WidgetTester tester) async {
  await jornadaPreparar(tester);
  await jornadaSesionDueno(tester);
  await tester.runAsync(() async {
    await LocalDb.instance.upsertMirror('suplementos', 5, {
      'id': 5,
      'nombre': 'Proteína de suero',
      'precio': 9500,
      'stock': 7,
    }, 1);
    await LocalDb.instance.upsertMirror('suplementos', 6, {
      'id': 6,
      'nombre': 'Creatina',
      'precio': 4500,
      'stock': 3,
    }, 2);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('embebida: sin pastilla de sync y una sola '
      'fila fina con Nuevo + contador + vista',
      (tester) async {
    await _sembrar(tester);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const SuplementosScreen(embebida: true),
    ));
    await tester.pumpAndSettle();

    // La sync sale del contenido.
    expect(find.byType(SyncBanner), findsNothing,
        reason: 'embebida: la pastilla «Hay cambios '
            'nuevos» ya no vive dentro del catálogo');

    // El contador se pinta UNA vez (antes vivía en
    // _cuerpo y la fila fusionada lo habría duplicado).
    expect(find.text('2 suplementos'), findsOneWidget);

    // Y comparte fila con «Nuevo» (solo icono en
    // embebida: se localiza por su tooltip) y con el
    // conmutador: los tres centros caen en el mismo eje
    // vertical.
    final yContador = tester.getCenter(find.text('2 suplementos')).dy;
    final yNuevo =
        tester.getCenter(find.byTooltip('Nuevo suplemento')).dy;
    final yVista =
        tester.getCenter(find.byIcon(Icons.grid_view_rounded)).dy;
    expect((yNuevo - yContador).abs(), lessThan(4));
    expect((yVista - yContador).abs(), lessThan(4));

    // El primer producto queda por debajo de esa fila,
    // sin otra fila de cromo entre medias: el contador es
    // el último elemento de cabecera antes del catálogo
    // plegable… y el producto existe en pantalla.
    expect(find.text('Proteína de suero'), findsWidgets);
    final yProducto =
        tester.getTopLeft(find.text('Proteína de suero').first).dy;
    expect(yProducto, greaterThan(yContador));
  });

  testWidgets('embebida a 360×800, escala 1,0: el '
      'contador respira (> 40 dp) y nada desborda',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sembrar(tester);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const SuplementosScreen(embebida: true),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final ancho =
        tester.getSize(find.text('2 suplementos')).width;
    expect(ancho, greaterThan(40),
        reason: 'el contador no puede quedar aplastado '
            'a 0 dp en un teléfono de 360 (ADJ-N141-06)');
  });

  testWidgets('embebida a 360×800, escala 1,3: el '
      'contador sigue legible (> 40 dp)', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sembrar(tester);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      builder: (ctx, hijo) => MediaQuery(
        data: MediaQuery.of(ctx)
            .copyWith(textScaler: const TextScaler.linear(1.3)),
        child: hijo!,
      ),
      home: const SuplementosScreen(embebida: true),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final ancho =
        tester.getSize(find.text('2 suplementos')).width;
    expect(ancho, greaterThan(40),
        reason: 'con la letra del sistema al 130 % los '
            'controles de la fila son de icono y no '
            'crecen: el contador conserva su ancho');
  });

  testWidgets('suelto: el banner de sync se queda y el '
      'contador se pinta una vez', (tester) async {
    await _sembrar(tester);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const SuplementosScreen(),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(SyncBanner), findsOneWidget,
        reason: 'en suelto el banner es la voz de sync '
            'de la pantalla: no se toca');
    expect(find.text('2 suplementos'), findsOneWidget);
  });
}
