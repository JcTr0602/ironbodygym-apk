/// 1.39 · Carril GC-resto (caza G-C visual, resto).
///
/// GC-05 cabecera desplegada al cambiar de pilar · GC-06/GC-15
/// celdas de Mi Turno Hoy · GC-07 pista con chevron · GC-08
/// segmentados de pilar a ancho completo · GC-09 Actividad al
/// eje de 16 · GC-10 horario en solo lectura · GC-11 botón de
/// EstadoVacio al eje de 16 · GC-12 rótulos de Ajustes ·
/// GC-13 logo contain · GC-14 botón de foto en oscuro.
///
/// Widget real donde la pieza es autónoma (EstadoVacio, pista,
/// Horario sin sesión de dueño sembrado desde la caché); el
/// resto se fija por fuente, como otros tests de la casa
/// (p. ej. G12-8), porque Home/Listas/Pilares exigen la BD y
/// la sesión completas y su verificación visual es del banco.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/horario_gym.dart';
import 'package:ironbody_gym/ui/primitivas.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _fuente(String ruta) => File(ruta).readAsStringSync();

String _cacheHorario() => jsonEncode([
      for (var d = 1; d <= 7; d++)
        {
          'dia_semana': d,
          'abierto': d != 7,
          'apertura_1': '06:00',
          'cierre_1': '12:00',
          'apertura_2': '16:00',
          'cierre_2': '21:00',
        },
    ]);

Future<bool> _esperar(WidgetTester tester, bool Function() cond,
    {int intentos = 40}) async {
  for (var i = 0; i < intentos; i++) {
    if (cond()) return true;
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump(const Duration(milliseconds: 80));
  }
  return cond();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // BD real (FFI) como en lote135_slx2_horario_test: sin
    // ella, AppLog no puede vaciar su buffer y reprograma
    // su flush con Timers que quedan pendientes al cerrar
    // el test de Horario.
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'http://127.0.0.1:9', publishableKey: 'dummy');
  });

  group('GC-11 · EstadoVacio', () {
    testWidgets('el botón de acción nace en el eje de 16, no a 32',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: EstadoVacio(
            icono: Icons.history_rounded,
            titulo: 'Sin actividad reciente',
            subtitulo: 'Sincroniza para actualizar.',
            textoAccion: 'Sincronizar',
            onAccion: _nada,
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      final boton = find.byType(BotonSecundario);
      expect(boton, findsOneWidget);
      expect(tester.getTopLeft(boton).dx, closeTo(16, 0.6),
          reason: 'GC-11: con el acolchado xxl el botón nacía a '
              '32 dp; la acción vive en el eje de página (16)');
    });
  });

  group('GC-07 · pista de desborde', () {
    testWidgets('con contenido que desborda se ve el chevron',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ScrollHorizontalConPista(
            colorFondo: Colors.white,
            child: const SizedBox(
              width: 900,
              height: 48,
              child: Center(child: Text('contenido ancho')),
            ),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget,
          reason: 'GC-07: el degradado solo no se percibía; el '
              'chevron anuncia que hay más contenido a la derecha');
      // El chevron vive en un AnimatedOpacity: con desborde
      // debe estar ENCENDIDO (opacidad 1), no solo presente.
      final opacidad = tester.widget<AnimatedOpacity>(
          find.ancestor(
              of: find.byIcon(Icons.chevron_right_rounded),
              matching: find.byType(AnimatedOpacity)));
      expect(opacidad.opacity, 1);
    });

    testWidgets('sin desborde no hay chevron', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ScrollHorizontalConPista(
            colorFondo: Colors.white,
            child: const SizedBox(
              width: 200,
              height: 48,
              child: Center(child: Text('corto')),
            ),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // Sin desborde el chevron existe en el árbol pero
      // apagado (AnimatedOpacity 0): eso es «no hay pista».
      final opacidad = tester.widget<AnimatedOpacity>(
          find.ancestor(
              of: find.byIcon(Icons.chevron_right_rounded),
              matching: find.byType(AnimatedOpacity)));
      expect(opacidad.opacity, 0);
    });
  });

  group('GC-10 · Horario en solo lectura', () {
    testWidgets(
        'sin sesión de dueño se VE el horario de la caché, '
        'sin controles de edición', (tester) async {
      // Alto generoso: las 7 tarjetas del horario se
      // construyen sin scroll (el ListView es perezoso y el
      // domingo cerrado quedaba bajo el pliegue a 800).
      tester.view.physicalSize = const Size(360, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues(
          {'cache_horarios_gym': _cacheHorario()});
      await tester.pumpWidget(const MaterialApp(home: HorarioGym()));
      expect(
        await _esperar(tester,
            () => find.text('Lunes').evaluate().isNotEmpty),
        isTrue,
        reason: 'GC-10: el horario sembrado en caché se enseña',
      );
      expect(find.text('Solo lectura: lo edita el dueño.'),
          findsOneWidget);
      expect(find.text('06:00–12:00 y 16:00–21:00'), findsWidgets,
          reason: 'las franjas de cada día abierto se leen');
      expect(find.text('Cerrado'), findsWidgets,
          reason: 'el domingo sembrado cerrado se dice cerrado');
      expect(
          find.text('Solo el dueño puede configurar el horario.'),
          findsNothing,
          reason: 'GC-10: fuera el texto pelado que no enseñaba '
              'el horario');
      expect(find.byType(Switch), findsNothing,
          reason: 'solo lectura: ningún control de edición');
      // Que el timeout de la RPC (12 s) dispare antes de
      // cerrar y con él el Timer de flush de AppLog (3 s)
      // que el error programa: si no, queda un Timer
      // pendiente al disponer el árbol.
      await tester.pump(const Duration(seconds: 20));
    });
  });

  group('fuente · resto de piezas', () {
    test('GC-05: _seleccionarPilar despliega la cabecera', () {
      final home = _fuente('lib/ui/home.dart');
      final i = home.indexOf('void _seleccionarPilar');
      expect(i, greaterThan(0));
      final cuerpo = home.substring(i, i + 900);
      expect(cuerpo.contains('_cabeceraPlegada = false;'), isTrue,
          reason: 'al cambiar de pilar la cabecera vuelve '
              'desplegada (GC-05)');
    });

    test('GC-06/GC-15: eje de la celda plana y radio de la onda',
        () {
      final home = _fuente('lib/ui/home.dart');
      // E3-G (dirección G-A aprobada por Jc el
      // 2026-11-26): la tarjeta del entrenador es ahora
      // la BANDA grafito — «Cobrado hoy» sigue PLANO
      // (F1-15: sin superficie ni flecha) con la celda
      // de la banda (_datoBanda), en el mismo eje que
      // la tocable, y la celda tocable de la banda
      // (_datoBandaTappable) conserva la onda al radio
      // sm de GC-15.
      final iBanda = home.indexOf('Widget _bandaTurno()');
      final iFinBanda =
          home.indexOf('Widget _bandaDinero()', iBanda);
      final banda = home.substring(iBanda, iFinBanda);
      // «Cobrado hoy» cuelga de la celda PLANA: los 60
      // caracteres previos a su rótulo nombran
      // _datoBanda( y no la variante tocable.
      final iCob = banda.indexOf("'Cobrado hoy'");
      final antesCob = banda.substring(iCob - 60, iCob);
      expect(antesCob.contains('_datoBanda('), isTrue,
          reason: 'GC-06 en la banda G-A: «Cobrado hoy» '
              'plano con la celda de la banda, en el '
              'mismo eje que la tocable');
      expect(antesCob.contains('Tappable'), isFalse,
          reason: '«Cobrado hoy» no se vuelve puerta');
      // Y «A entregar» (su última aparición en la
      // banda: la rama del turno abierto) cuelga de la
      // celda TOCABLE.
      final iEnt = banda.lastIndexOf("'A entregar'");
      final antesEnt = banda.substring(iEnt - 60, iEnt);
      expect(antesEnt.contains('_datoBandaTappable('),
          isTrue,
          reason: 'la tocable de la banda es «A entregar»');
      final i = home.indexOf('Widget _datoBandaTappable');
      final cuerpo = home.substring(i, i + 700);
      expect(cuerpo.contains('BorderRadius.circular(AppRadio.sm)'),
          isTrue,
          reason: 'GC-15: la onda del InkWell va al radio sm de '
              'la decoración');
      expect(cuerpo.contains('BorderRadius.circular(AppRadio.md)'),
          isFalse);
    });

    test('GC-08: los tres pilares a ancho completo, sin pista',
        () {
      for (final f in [
        'lib/ui/pilar_tienda.dart',
        'lib/ui/pilar_negocio.dart',
      ]) {
        final s = _fuente(f);
        expect(s.contains('width: double.infinity'), isTrue,
            reason: '$f: segmentado a ancho completo (GC-08)');
        expect(s.contains('ScrollHorizontalConPista'), isFalse,
            reason: '$f: fuera el segmentado con pista/centrado');
      }
      // 1.40 (E1-G1, defecto de campo #4 del 2026-11-25):
      // el pilar Clientes ya NO lleva el segmentado a
      // ancho completo — partía las palabras por sílabas
      // en pantallas reales — sino pastillas ChoiceChip
      // de ancho por contenido. El pin se mueve a la
      // composición nueva ordenada: pastillas presentes,
      // ni pista ni retorno del ancho completo.
      final clientes = _fuente('lib/ui/pilar_clientes.dart');
      expect(clientes.contains('ChoiceChip'), isTrue,
          reason: 'pilar_clientes: la tira vive en pastillas '
              'de ancho por contenido (E1-G1)');
      expect(clientes.contains('ScrollHorizontalConPista'),
          isFalse,
          reason: 'pilar_clientes: fuera el segmentado con '
              'pista/centrado');
      expect(clientes.contains('width: double.infinity'),
          isFalse,
          reason: 'pilar_clientes: el segmentado a ancho '
              'completo no vuelve (defecto de campo #4)');
    });

    test('GC-09: Actividad sin la familia de 12 citada', () {
      // INT-GESTION (2026-11-27): la comparación se hace sin
      // espacios. ACT-IMPL partió el literal del eje 16 en dos
      // líneas al reescribir Actividad y el contains crudo
      // dejó de verlo con el VALOR intacto (lg, 8, lg, 0). La
      // guarda fija las mismas secuencias de tokens (la
      // familia de 12 prohibida, el eje 16 presente); solo
      // deja de depender del ajuste de línea de cada frente.
      final s = _fuente('lib/ui/actividad.dart')
          .replaceAll(RegExp(r'\s+'), '');
      expect(s.contains('fromLTRB(12,8,12,0)'), isFalse);
      expect(s.contains('fromLTRB(12,0,12,4)'), isFalse);
      expect(s.contains('fromLTRB(12,0,12,8)'), isFalse);
      expect(
          s.contains('fromLTRB(AppEspacio.lg,8,AppEspacio.lg,0)'),
          isTrue);
    });

    test('GC-12/GC-13/GC-14: ajustes, login y ficha', () {
      // 1.40 (ADJ-SISG-10): la _seccion de Ajustes murió —
      // los grupos viven en Tarjeta con EncabezadoSeccion
      // vía _grupo, igualando admin_secciones. El literal
      // de GC-12 («sin los 4 dp extra») se traslada: el
      // grupo nuevo existe y el relleno viejo no vuelve.
      expect(
          _fuente('lib/ui/ajustes.dart').contains('Widget _grupo('),
          isTrue,
          reason: 'GC-12 tras SISG-10: los grupos de '
              'Ajustes son _grupo en Tarjeta');
      expect(
          _fuente('lib/ui/ajustes.dart')
              .contains('EdgeInsets.fromLTRB(0, 16, 0, 4)'),
          isFalse,
          reason: 'GC-12: el relleno de la _seccion vieja '
              'no vuelve');
      final login = _fuente('lib/ui/login.dart');
      final i = login.indexOf("Image.asset('assets/logo.jpg'");
      expect(login.substring(i, i + 400).contains('BoxFit.contain'),
          isTrue,
          reason: 'GC-13: el logo ya no se recorta con cover');
      final ficha = _fuente('lib/ui/ficha_secciones.dart');
      final j = ficha.indexOf('Widget _botonFoto');
      final cuerpo = ficha.substring(j, j + 1200);
      expect(cuerpo.contains('AppColores.borde(context)'), isTrue,
          reason: 'GC-14: borde con el token de borde');
      expect(cuerpo.contains('AppColores.superficie(context)'),
          isTrue,
          reason: 'GC-14: superficie por tema en oscuro');
    });
  });
}

void _nada() {}
