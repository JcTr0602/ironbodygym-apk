/// ARGON-RESTO-A — correcciones de la adjudicación del
/// veredicto de Argón sobre el Directorio de la 1.38:
///
/// D1 · el botón «Filtros» (36 nominales con densidad
/// compacta y objetivo encogido → 28 reales) y las
/// acciones del pilar (40 nominales → 32 reales) quedaban
/// bajo el suelo táctil de la casa. Hoy: 40 dp reales con
/// objetivo acolchado en ambos. Este test MIDE los
/// botones renderizados a 360×800.
///
/// D2 · «Control de Acceso» compartía la fila a partes
/// iguales con «Inscribir» y su rótulo se encogía a
/// ~10 px. Hoy: flex 3 contra 2 y estilo propio de
/// contorno. El test compara el hueco que el árbol
/// deja al rótulo a 360 dp contra su ancho natural en
/// la fuente del sistema (TextPainter sobre Roboto):
/// la razón debe ser ≥0,9.
///
/// D4 · el panel RECIENTES se quedaba visible con un
/// filtro activo (parecía parte del resultado filtrado)
/// y sus filas no recibían la marca de pausa. Hoy: el
/// panel solo vive en la vista sin filtrar y sus filas
/// llevan `enPausa` como las de resultados.
///
/// Arnés: el de gestion138_recientes_panel_test (BD FFI
/// + espejo sembrado + recientes en SharedPreferences).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/pilar_clientes.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _kPanel = ValueKey('directorio-recientes-panel');
const _kFiltros = ValueKey('directorio-filtros');

Future<void> _preparar(WidgetTester tester) async {
  const canalEventos = EventChannel('com.llfbandit.app_links/events');
  const canalMensajes = MethodChannel('com.llfbandit.app_links/messages');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockStreamHandler(
          canalEventos, MockStreamHandler.inline(onListen: (_, __) {}));
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(canalMensajes, (_) async => null);
  await tester.runAsync(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    // El reciente está EN PAUSA (estado congelado): su
    // fila del panel debe nacer con la marca, como la de
    // resultados.
    await LocalDb.instance.upsertMirror('clientes', 77, {
      'id': 77,
      'nombre': 'Reciente Uno',
      'telefono': '58190077',
      'pagado_hasta': '2027-01-01',
      'estado': 'congelado',
      'activo': 1,
    }, 1);
    await LocalDb.instance.upsertMirror('clientes', 78, {
      'id': 78,
      'nombre': 'Otro Cliente',
      'telefono': '58190078',
      'pagado_hasta': '2027-01-01',
      'estado': 'activo',
      'activo': 1,
    }, 1);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('directorio_recientes_v1', ['77']);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // La fuente REAL (Roboto): sin cargarla, el glifo
    // de prueba es ~60 % más ancho que el de la app y
    // la medición de D2 (cuánto se encoge el rótulo)
    // no mide nada real. Mismo patrón que el arnés de
    // la ficha.
    const dirFuentes =
        '/home/hatch/flutter-sdk/flutter/bin/cache/artifacts/material_fonts';
    final loader = FontLoader('Roboto');
    for (final f in [
      'Roboto-Regular.ttf',
      'Roboto-Medium.ttf',
      'Roboto-Bold.ttf'
    ]) {
      final bytes = await File('$dirFuentes/$f').readAsBytes();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
  });

  testWidgets('D1 · el botón «Filtros» renderiza ≥40 dp '
      'a 360×800', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _preparar(tester);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.oscuro(),
      home: const BuscarScreen(),
    ));
    await tester.pumpAndSettle();
    final boton = find.byKey(_kFiltros);
    expect(boton, findsOneWidget);
    final alto = tester.getSize(boton).height;
    expect(alto, greaterThanOrEqualTo(40),
        reason: 'el botón de filtros mide $alto dp '
            'renderizados; con densidad compacta y '
            'objetivo encogido medía 28');
    expect(tester.takeException(), isNull);
  });

  testWidgets('D4 · con un filtro activo el panel '
      'RECIENTES desaparece, y su fila lleva la pausa',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _preparar(tester);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.oscuro(),
      home: const BuscarScreen(),
    ));
    await tester.pumpAndSettle();

    // Sin filtrar: el panel vive y su fila trae la pausa.
    final panel = find.byKey(_kPanel);
    expect(panel, findsOneWidget);
    final filaPanel = find.descendant(
        of: panel, matching: find.byType(FilaCliente));
    expect(filaPanel, findsOneWidget);
    expect(tester.widget<FilaCliente>(filaPanel).enPausa, isTrue,
        reason: 'la fila del panel recibe la marca de '
            'pausa como la de resultados');

    // Al filtrar por estado, el panel se va: no es parte
    // del resultado filtrado.
    await tester.tap(find.byKey(_kFiltros));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Vencidos'));
    await tester.pumpAndSettle();
    expect(find.byKey(_kPanel), findsNothing,
        reason: 'con un filtro activo el panel de '
            'recientes no se muestra');
    expect(tester.takeException(), isNull);
  });

  testWidgets('D1+D2 · acciones del pilar: 40 dp reales '
      'y «Control de Acceso» sin encoger a 360 dp',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    Widget app() => MaterialApp(
          theme: AppTema.oscuro(),
          home: Scaffold(
            body: AccionesPilarClientes(
              esDueno: true,
              plegadas: false,
              onInscribir: () {},
              onAcceso: () {},
              onPapelera: () {},
            ),
          ),
        );
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    for (final k in ['clientes-inscribir', 'clientes-acceso']) {
      final alto =
          tester.getSize(find.byKey(ValueKey(k))).height;
      expect(alto, greaterThanOrEqualTo(40),
          reason: '$k mide $alto dp renderizados; con '
              'densidad compacta y objetivo encogido '
              'medía 32');
    }
    // D2 medido sin depender de la fuente del entorno
    // de test (su glifo por defecto es ~60 % más ancho
    // que el real y falsearía cualquier comparación
    // visual): el HUECO que el árbol deja al rótulo a
    // 360 dp (el ancho del FittedBox, puro layout)
    // contra el ANCHO NATURAL del rótulo en la fuente
    // del sistema (Roboto, cargada en el setUpAll),
    // calculado con TextPainter y el estilo exacto
    // del botón (etiqueta w600).
    final hueco = tester
        .getSize(find.ancestor(
            of: find.text('Control de Acceso'),
            matching: find.byType(FittedBox)))
        .width;
    final pintor = TextPainter(
      text: TextSpan(
        text: 'Control de Acceso',
        style: AppTexto.etiqueta.copyWith(
            fontWeight: FontWeight.w600, fontFamily: 'Roboto'),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final natural = pintor.width;
    final razon = hueco / natural;
    expect(razon, greaterThanOrEqualTo(0.9),
        reason: 'a 360 dp el rótulo dispone de '
            '${hueco.toStringAsFixed(0)} dp para sus '
            '${natural.toStringAsFixed(0)} naturales '
            '(razón ${razon.toStringAsFixed(2)}); con el '
            'reparto a partes iguales se encogía a '
            '~10 px');
    expect(tester.takeException(), isNull);
  });
}
