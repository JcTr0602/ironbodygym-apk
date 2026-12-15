/// 1.51 · PIEZA B DE CAMPO — Papelera a ancho real de teléfono.
///
/// Defecto de campo de Jc (captura, 2026-12-15): a 360/384 dp
/// cada fila de la Papelera aplasta el NOMBRE a 2–3 letras
/// («Al…», «An…»), el botón «Recuperar» se come la fila,
/// «Renovar» queda al borde y bajo el nombre sale una píldora
/// rojo oscuro VACÍA.
///
/// La píldora vacía es el BadgeEstado de estado vencido de la
/// FilaCliente compartida (lib/ui/buscar.dart:3860 lo pinta;
/// lib/ui/componentes.dart, BadgeEstado.build, escalón 0): con
/// la columna del nombre exprimida a ~24 dp por el trailing
/// (Recuperar + Renovar en la MISMA fila, junto al checkbox y
/// al avatar de 56), el badge cae por debajo de su mínimo y
/// pinta solo el contenedor con tinte de error y el texto
/// elidido entero.
///
/// Este archivo es a la vez:
///  - el arnés de capturas ANTES/DESPUÉS (con
///    --dart-define=G151_CAPTURAS=true vuelca PNG reales a
///    ~/workspace/cola-123/gestion_151/capturas_papelera/,
///    nombre según --dart-define=FASE=antes|despues), y
///  - el test discriminante de layout a 360 dp: contra la base
///    el nombre visible mide <150 dp y las acciones comparten
///    fila con el nombre (ROJO); con la cura, el nombre respira
///    en su línea y las acciones van en una segunda línea
///    subordinada (VERDE).
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/papelera.dart';

import 'jornada_ayudas.dart';

const _fase = String.fromEnvironment('FASE', defaultValue: 'antes');
const _capturasHabilitadas = bool.fromEnvironment('G151_CAPTURAS');
const _dirCapturas =
    '/home/hatch/workspace/cola-123/gestion_151/capturas_papelera';

const _nombreLargo = 'Alejandro Fernández Domínguez';

Future<void> _cargarManrope() async {
  final loader = FontLoader('Manrope');
  for (final f in [
    'Manrope-Regular.ttf',
    'Manrope-Medium.ttf',
    'Manrope-SemiBold.ttf',
    'Manrope-Bold.ttf',
    'Manrope-ExtraBold.ttf',
  ]) {
    final bytes = await File('assets/fonts/$f').readAsBytes();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
  const dir =
      '/home/hatch/flutter-sdk/flutter/bin/cache/artifacts/material_fonts';
  final iconos = FontLoader('MaterialIcons');
  final otf = await File('$dir/MaterialIcons-Regular.otf').readAsBytes();
  iconos.addFont(Future.value(ByteData.view(otf.buffer)));
  await iconos.load();
}

/// PNG 1×1 (pixel rojo) que hace de foto local del primer
/// cliente: la fila resuelve `foto_local` desde disco.
Future<String> _fotoLocalDePrueba() async {
  const b64 =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg==';
  final f = File('${Directory.systemTemp.path}/g151_foto_prueba.png');
  await f.writeAsBytes(Uri.parse('data:image/png;base64,$b64')
      .data!
      .contentAsBytes());
  return f.path;
}

Future<void> _sembrar(WidgetTester tester) async {
  // La E/S real va en runAsync: en la zona falsa de
  // testWidgets un Future de disco sin runAsync no completa
  // nunca (cuelgue cazado en la primera corrida del arnés).
  final foto = await tester.runAsync(_fotoLocalDePrueba);
  await tester.runAsync(() async {
    await LocalDb.instance.upsertMirror('clientes', 910, {
      'id': 910,
      'nombre': _nombreLargo,
      'estado': 'inactivo',
      'carnet': '95010100910',
      'telefono': '53100910',
      'pagado_hasta': '2026-08-01',
      'foto_local': foto,
    }, 1);
    await LocalDb.instance.upsertMirror('clientes', 911, {
      'id': 911,
      'nombre': 'Ana María Pérez González',
      'estado': 'inactivo',
      'carnet': '98020200911',
      'telefono': '53200911',
      // Sin pagado_hasta: chip «SIN PAGOS».
    }, 1);
  });
}

Future<GlobalKey> _montar(WidgetTester tester, double ancho) async {
  tester.view.physicalSize = Size(ancho, 740);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await jornadaSesionDueno(tester);
  final k = GlobalKey();
  await tester.pumpWidget(MaterialApp(
    theme: AppTema.tacticoOscuro(),
    home: RepaintBoundary(key: k, child: const PapeleraScreen()),
  ));
  await jornadaDrenar(tester, vueltas: 12);
  await jornadaEsperar(tester, find.text('Recuperar').first);
  return k;
}

Future<void> _capturar(
    WidgetTester tester, GlobalKey key, String nombre) async {
  if (!_capturasHabilitadas) return;
  await tester.pump(const Duration(milliseconds: 120));
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2.0);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory(_dirCapturas);
    await dir.create(recursive: true);
    await File('${dir.path}/$nombre')
        .writeAsBytes(bytes!.buffer.asUint8List());
  });
}

Finder _textoNombre() => find.byWidgetPredicate((w) =>
    w is Text &&
    w.textSpan != null &&
    w.textSpan!.toPlainText().startsWith(_nombreLargo));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
    await _cargarManrope();
  });

  for (final ancho in [384.0, 360.0]) {
    testWidgets('captura papelera a ${ancho.toInt()} dp (fase $_fase)',
        (tester) async {
      await jornadaPreparar(tester);
      await _sembrar(tester);
      final k = await _montar(tester, ancho);
      expect(find.byType(FilaCliente), findsNWidgets(2));
      // La captura va ANTES de la aserción de excepciones: en
      // la fase «antes» el desborde ES el defecto y la foto
      // debe existir igualmente como evidencia.
      await _capturar(tester, k, '${_fase}_${ancho.toInt()}.png');
      expect(tester.takeException(), isNull,
          reason: 'sin excepciones de layout a ${ancho.toInt()} dp');
      await jornadaCerrarCascara(tester);
    });
  }

  testWidgets(
      'discriminante 360 dp · el nombre manda y las acciones van '
      'subordinadas en segunda línea', (tester) async {
    await jornadaPreparar(tester);
    await _sembrar(tester);
    await _montar(tester, 360);

    // El nombre: su caja visible debe respirar (en la base el
    // trailing en la misma fila la deja en ~24 dp: «Al…»).
    final nombre = _textoNombre();
    expect(nombre, findsOneWidget);
    final anchoNombre = tester.getSize(nombre).width;
    expect(anchoNombre, greaterThanOrEqualTo(150),
        reason: 'el nombre debe ocupar su propia línea con ancho '
            'razonable a 360 dp (medido: $anchoNombre)');

    // La píldora de estado NO puede salir vacía: el badge de la
    // primera fila lleva su texto («Hace … días · venció») y
    // mide lo bastante para leerlo.
    final badge = find
        .descendant(
            of: find.byType(FilaCliente).first,
            matching: find.byType(BadgeEstado))
        .first;
    expect(badge, findsOneWidget);
    final anchoBadge = tester.getSize(badge).width;
    expect(anchoBadge, greaterThanOrEqualTo(100),
        reason: 'el badge de estado no puede quedar exprimido a '
            'una píldora vacía (medido: $anchoBadge)');
    expect(tester.widget<BadgeEstado>(badge).texto, isNotEmpty);

    // Las acciones existen, conservan el suelo táctil de 48 dp
    // y van DEBAJO de la línea del nombre (segunda línea
    // subordinada), no compitiendo con él en su fila.
    for (final etiqueta in ['Recuperar', 'Renovar']) {
      final boton = find.ancestor(
          of: find.text(etiqueta).first,
          matching:
              find.byWidgetPredicate((w) => w is ButtonStyleButton));
      expect(boton, findsOneWidget, reason: etiqueta);
      expect(tester.getSize(boton).height, greaterThanOrEqualTo(48),
          reason: '$etiqueta conserva el suelo táctil de 48 dp');
      expect(tester.getTopLeft(boton).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(nombre).dy),
          reason: '$etiqueta debe ir en la segunda línea, bajo el '
              'nombre, no en su misma fila');
    }

    // Checkbox de selección intacto.
    expect(
        find.descendant(
            of: find.byType(FilaCliente).first,
            matching: find.byType(Checkbox)),
        findsOneWidget);

    // AÑADIDO 14:23 · descubribilidad del borrado definitivo:
    // SIN selección debe verse la pista de que marcando la
    // casilla aparece «Eliminar» (en la base la opción es
    // invisible hasta seleccionar: no hay ningún «Eliminar»
    // en pantalla).
    expect(find.textContaining('marca la casilla'), findsOneWidget,
        reason: 'sin selección debe entenderse cómo llegar a '
            '«Eliminar definitivamente»');
    expect(tester.takeException(), isNull);
    await jornadaCerrarCascara(tester);
  });

  // Barra de selección: diagnóstico CONFIRMADO en campo
  // (capturas de Jc 14:16 y 14:33): en la base el Row de la
  // barra (columna de textos sin Expanded + Spacer +
  // «Seleccionar todo» + «Eliminar») DESBORDA a 360/384 dp y
  // los botones quedan fuera de pantalla a la derecha — el
  // «Eliminar» existe pero es inalcanzable.
  for (final ancho in [360.0, 384.0]) {
    testWidgets(
        'barra de selección a ${ancho.toInt()} dp · «Eliminar» '
        'visible y tocable (fase $_fase)', (tester) async {
      await jornadaPreparar(tester);
      await _sembrar(tester);
      final k = await _montar(tester, ancho);
      // Marcar la casilla del primer cliente: aparece la barra
      // «1 seleccionados» con el botón rojo «Eliminar».
      await tester.tap(find.byType(Checkbox).first);
      await jornadaDrenar(tester, vueltas: 4);
      expect(find.text('1 seleccionados'), findsOneWidget);
      expect(find.text('Eliminar'), findsOneWidget);
      // Con selección, la pista de descubribilidad sobra.
      expect(find.textContaining('marca la casilla'), findsNothing);
      // La captura va ANTES de las aserciones de la compuerta:
      // en la fase «antes» el desborde es el defecto y la foto
      // de la barra rota debe existir como evidencia.
      await _capturar(
          tester, k, '${_fase}_seleccion_${ancho.toInt()}.png');
      // LA compuerta: sin desborde y con AMBOS botones dentro
      // del ancho de la pantalla (en la base el Row desborda
      // con RenderFlex overflowed y los botones salen por la
      // derecha).
      expect(tester.takeException(), isNull,
          reason: 'la barra de selección no debe desbordar a '
              '${ancho.toInt()} dp');
      for (final etiqueta in ['Eliminar', 'Seleccionar todo']) {
        final rect = tester.getRect(find.text(etiqueta));
        expect(rect.right, lessThanOrEqualTo(ancho),
            reason: '«$etiqueta» debe quedar DENTRO de la '
                'pantalla a ${ancho.toInt()} dp (right=${rect.right})');
        expect(rect.left, greaterThanOrEqualTo(0),
            reason: '«$etiqueta» visible a ${ancho.toInt()} dp');
      }
      await jornadaCerrarCascara(tester);
    });
  }
}
