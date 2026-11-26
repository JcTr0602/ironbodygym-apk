/// 1.40 (E1-G-NAV): cazadores de los dos defectos de campo
/// de la cáscara y el pilar Clientes.
///
/// E1-G-1 · El atrás del sistema salía de la app desde
/// cualquier pilar (DEFECTOS_CAMPO §1): la cáscara es una
/// ruta raíz con pilares por IndexedStack. Cazador: con un
/// pilar activo, el atrás vuelve al Mostrador y la app
/// sigue viva; solo desde el Mostrador el PopScope deja
/// salir. Y una pantalla empujada (la Lupa) se cierra con
/// el atrás SIN cambiar de pilar: las rutas hijas no pasan
/// por el PopScope de la cáscara.
///
/// E1-G-2 · La tira segmentada partía las etiquetas por
/// sílabas a 360 dp con la letra grande (DEFECTOS_CAMPO §4
/// + REDISENO_FICHA §4): el SegmentedButton expandido
/// repartía ~82 dp por segmento. Cazador a 360 dp y escala
/// de texto 1,45 (el techo conjunto de la casa): ya no hay
/// SegmentedButton en el pilar, cada etiqueta vive en una
/// pastilla de ancho por contenido y su texto se pinta en
/// UNA línea (ancho ≫ alto; partido serían ~4 líneas
/// estrechas y altas), la tira conserva su alto de una
/// línea y tocar una pastilla cambia de segmento. A esa
/// escala las últimas pastillas nacen fuera de pantalla:
/// se traen con ensureVisible, como hace el dedo (receta
/// de la matriz, RD-8).
///
/// Entorno: el del banco de widgets (sin sesión Supabase →
/// Home corre como NO dueño, 3 pastillas; la del dueño, con
/// «Avisos WhatsApp», se monta aparte con el pilar solo).
/// Viewport de teléfono real y nada de pumpAndSettle, como
/// en la costura del marco (yunque_132_marco_costura); el
/// drenaje y el cierre son las recetas de la matriz
/// (compuertas_132_matriz): los futuros de sqflite_ffi no
/// completan solo con pumps de la zona falsa y la cáscara
/// deja temporizadores en vuelo que hay que dejar morir.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/bandeja_whatsapp.dart';
import 'package:ironbody_gym/ui/home.dart';
import 'package:ironbody_gym/ui/listas.dart';
import 'package:ironbody_gym/ui/lupa_universal.dart';
import 'package:ironbody_gym/ui/marco.dart';
import 'package:ironbody_gym/ui/pilar_clientes.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _avanzarTiempo(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(seconds: 11));
  }
}

/// Drenaje realista (receta de la matriz): ventanas reales
/// de E/S intercaladas con pumps.
Future<void> _drenar(WidgetTester tester,
    {int vueltas = 16, int ms = 120}) async {
  for (var i = 0; i < vueltas; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration(milliseconds: ms));
    });
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Asentado largo (receta de la matriz): zancadas grandes
/// de tiempo falso + giros reales de E/S. Los temporizadores
/// de 10 s que sqflite crea al esperar el cerrojo de la BD
/// (las lecturas de la foto de sync) solo se apagan dejando
/// pasar su plazo en tiempo falso.
Future<void> _asentar(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump(const Duration(seconds: 65));
  }
}

/// Cierre de los tests de cáscara (receta de la matriz):
/// desmontar el árbol y dar giros reales de E/S para que
/// los temporizadores de servicio mueran antes del
/// invariante del arnés.
Future<void> _cerrarCascara(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Monta HomeScreen y despeja los diálogos de arranque,
/// igual que la costura del marco.
Future<void> _montarHome(WidgetTester tester,
    {double ancho = 420, double escalaTexto = 1.0}) async {
  tester.view.physicalSize = Size(ancho, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (ctx) => MediaQuery(
        data: MediaQuery.of(ctx)
            .copyWith(textScaler: TextScaler.linear(escalaTexto)),
        child: const HomeScreen(),
      ),
    ),
  ));
  await _avanzarTiempo(tester);
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(seconds: 2));
  });
  await tester.pump(const Duration(milliseconds: 300));
  for (var i = 0; i < 6; i++) {
    if (find.byType(AlertDialog).evaluate().isEmpty) break;
    Navigator.of(tester.element(find.byType(HomeScreen)))
        .popUntil((r) => r.isFirst);
    await tester.pump(const Duration(milliseconds: 400));
  }
}

/// Toca una pastilla de la tira: si nació fuera de la
/// pantalla (fila desplazable), se trae primero, como
/// hace el dedo (receta de la matriz).
Future<void> _tocarPastilla(WidgetTester tester, Finder pastilla) async {
  await tester.ensureVisible(pastilla);
  await tester.pump(const Duration(milliseconds: 250));
  await tester.tap(pastilla);
  await _drenar(tester, vueltas: 5, ms: 80);
}

int _pilarActivo(WidgetTester tester) => tester
    .widget<BarraPilares>(find.byKey(const ValueKey('marco-pilares')))
    .activo;

/// El PopScope de la cáscara: el que envuelve al Scaffold
/// raíz (los de los editores envuelven otras cosas y viven
/// en rutas empujadas, fuera de este árbol).
PopScope<dynamic> _popScopeCascara(WidgetTester tester) =>
    tester.widget<PopScope<dynamic>>(find.byWidgetPredicate(
        (w) => w is PopScope && w.child is Scaffold));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  setUp(() async {
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    MarcoNav.reiniciar();
  });

  group('E1-G-1 · atrás de la cáscara', () {
    testWidgets('desde un pilar vuelve al Mostrador, no sale',
        (tester) async {
      await _montarHome(tester);
      expect(_pilarActivo(tester), 0);
      // En el Mostrador, el PopScope deja salir.
      expect(_popScopeCascara(tester).canPop, isTrue);

      await tester.tap(find.byKey(const ValueKey('pilar-tab-clientes')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PilarClientes), findsOneWidget);
      expect(_pilarActivo(tester), 1);
      // Fuera del Mostrador, el PopScope retiene el atrás.
      expect(_popScopeCascara(tester).canPop, isFalse);

      await tester.binding.handlePopRoute();
      await _drenar(tester, vueltas: 4, ms: 60);

      // La app sigue viva, en el Mostrador.
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(_pilarActivo(tester), 0);
      expect(tester.takeException(), isNull);
      await _cerrarCascara(tester);
    });

    testWidgets('una pantalla empujada se cierra sin cambiar de pilar',
        (tester) async {
      await _montarHome(tester);
      await tester.tap(find.byKey(const ValueKey('pilar-tab-clientes')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(_pilarActivo(tester), 1);

      // La Lupa se empuja con _ir (ruta propia) sobre el pilar.
      await tester.tap(find.byKey(const ValueKey('marco-lupa')));
      await _drenar(tester, vueltas: 6, ms: 80);
      expect(find.byType(LupaUniversalScreen), findsOneWidget);

      await tester.binding.handlePopRoute();
      // La ruta saliente permanece en el árbol durante su
      // animación (220 ms de RutaIron): drenar pasado ese
      // margen, como el _volver de la matriz.
      await _drenar(tester, vueltas: 12, ms: 100);

      // La ruta hija se cerró y el pilar NO se movió: el
      // PopScope de la cáscara no intervino.
      expect(find.byType(LupaUniversalScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(_pilarActivo(tester), 1);
      expect(tester.takeException(), isNull);
      // El viaje de la Lupa deja lecturas de sync esperando
      // el cerrojo de la BD con temporizador de 10 s: hay
      // que dejarlos vencer antes de desmontar.
      await _asentar(tester);
      await _cerrarCascara(tester);
    });
  });

  group('E1-G-2 · tira de pastillas del pilar Clientes', () {
    testWidgets('a 360 dp y escala 1,45 ninguna etiqueta se parte',
        (tester) async {
      await _montarHome(tester, ancho: 360, escalaTexto: 1.45);
      await tester.tap(find.byKey(const ValueKey('pilar-tab-clientes')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PilarClientes), findsOneWidget);

      // El control viejo ya no existe en el pilar.
      expect(
          find.descendant(
              of: find.byType(PilarClientes),
              matching: find.byType(SegmentedButton)),
          findsNothing);

      // Cada etiqueta, en su pastilla y en UNA línea: el
      // texto partido por sílabas mediría estrecho y alto
      // (~4 líneas); en una línea es ancho y bajo.
      for (final etiqueta in [
        'Directorio',
        'Vencimientos',
        'Invitados/Plus',
      ]) {
        final texto = find.descendant(
            of: find.byType(PilarClientes),
            matching: find.text(etiqueta));
        expect(texto, findsOneWidget, reason: 'pastilla «$etiqueta»');
        final t = tester.widget<Text>(texto);
        expect(t.softWrap, isFalse,
            reason: '«$etiqueta» no puede partirse');
        final medida = tester.getSize(texto);
        expect(medida.width, greaterThan(medida.height * 2),
            reason: '«$etiqueta» se pinta en una línea '
                '(${medida.width}×${medida.height})');
      }

      // La tira conserva el alto de UNA línea de pastillas
      // (con el alto de 4 líneas de sílabas medía >150 dp).
      final tira = find.descendant(
          of: find.byType(PilarClientes),
          matching: find.byType(SingleChildScrollView));
      expect(tira, findsOneWidget);
      expect(tester.getSize(tira).height, lessThan(72));

      // Y las pastillas siguen cambiando de segmento.
      await _tocarPastilla(tester, find.text('Vencimientos'));
      expect(find.byType(ListasScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _cerrarCascara(tester);
    });

    testWidgets('el dueño ve sus 4 pastillas, también sin partirse',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => MediaQuery(
            data: MediaQuery.of(ctx)
                .copyWith(textScaler: const TextScaler.linear(1.45)),
            child: const Scaffold(body: PilarClientes(esDueno: true)),
          ),
        ),
      ));
      await _avanzarTiempo(tester);

      for (final etiqueta in [
        'Directorio',
        'Vencimientos',
        'Invitados/Plus',
        'Avisos WhatsApp',
      ]) {
        final texto = find.text(etiqueta);
        expect(texto, findsOneWidget, reason: 'pastilla «$etiqueta»');
        final medida = tester.getSize(texto);
        expect(medida.width, greaterThan(medida.height * 2),
            reason: '«$etiqueta» se pinta en una línea '
                '(${medida.width}×${medida.height})');
      }

      await _tocarPastilla(tester, find.text('Avisos WhatsApp'));
      expect(find.byType(BandejaWhatsappScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _cerrarCascara(tester);
    });
  });
}
