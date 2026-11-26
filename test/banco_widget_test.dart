/// Banco de pruebas widget en el host — batería v1 (opción 2,
/// aprobada por Jc 2026-10-30 «a ver cómo va»).
///
/// Qué es: pruebas widget que bombean piezas REALES de la app en
/// este host, sin emulador y sin app instalada. Cubren que la
/// pantalla construye, que los botones existen y que tocarlos
/// dispara su acción. NO cubren: la app instalada, el sync real
/// contra el servidor, el flujo con sesión de dueño (sin harness
/// de sesión Supabase: todo corre como NO dueño) ni el offline
/// con corte de red (eso lo cubren los tests unitarios de
/// ops_queue/sync). La ruta del dueño y los conteos exactos de
/// Home son v2, cuando se escriba el contrato de conteo de Home
/// y el harness de sesión.
///
/// LÍMITE DEL HARNESS (probado 2026-10-31, 3 sondas): bajo
/// FakeAsync, las lecturas FFI de LocalDb NO resuelven (ni con
/// 100 pumps): la pantalla queda en su estado de carga. Por eso
/// las pruebas de pantalla afirman SOLO el estado inicial
/// (título / aviso / rama sin dueño), nunca el contenido
/// cargado, y NUNCA usan pumpAndSettle sobre una pantalla con
/// spinner (el spinner anima para siempre y pumpAndSettle
/// agota su timeout). El contenido cargado lo cubren los tests
/// unitarios de negocio/servicios. Los avisos «database has
/// been locked» del log son el mismo fenómeno (lecturas
/// pendientes que nunca resuelven bajo FakeAsync), no un
/// problema de la app: en producción y en unitarios resuelven
/// en milisegundos.
///
/// Requisito de corrida: NO correr en paralelo con la suite
/// completa — ambas usan la misma BD de tests
/// (.dart_tool/sqflite_common_ffi/databases/ironbody.db) y los
/// setUp se la borran entre sí (fallos 5/522). El script
/// `banco-nocturno/correr_bateria.sh` corre solo la batería.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/dashboard.dart';
import 'package:ironbody_gym/ui/gympedia.dart';
import 'package:ironbody_gym/ui/home.dart';
import 'package:ironbody_gym/ui/servicios.dart';
import 'package:ironbody_gym/ui/skeleton.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Widget _envolver(Widget hijo) =>
    MaterialApp(home: Scaffold(body: hijo));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    // Sin sesión: todo corre como NO dueño (ver cabecera).
    await Supabase.initialize(
        url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  setUp(() async {
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db; // dispara onCreate
  });

  group('banco · sistema', () {
    testWidgets('BotonPrimario: tocar dispara, deshabilitado no',
        (tester) async {
      var toques = 0;
      await tester.pumpWidget(_envolver(BotonPrimario(
          texto: 'Guardar', onPressed: () => toques++)));
      await tester.tap(find.text('Guardar'));
      expect(toques, 1);
      await tester.pumpWidget(
          _envolver(const BotonPrimario(texto: 'Guardar')));
      await tester.tap(find.text('Guardar'));
      expect(toques, 1);
    });

    testWidgets('Tarjeta: onTap dispara al tocar', (tester) async {
      var toques = 0;
      await tester.pumpWidget(_envolver(Tarjeta(
          onTap: () => toques++,
          child: const Text('Contenido'))));
      await tester.tap(find.text('Contenido'));
      expect(toques, 1);
    });

    testWidgets('EstadoVacio: la acción dispara', (tester) async {
      var toques = 0;
      await tester.pumpWidget(_envolver(EstadoVacio(
          icono: Icons.inbox,
          titulo: 'Sin datos',
          textoAccion: 'Actualizar',
          onAccion: () => toques++)));
      await tester.tap(find.text('Actualizar'));
      expect(toques, 1);
    });

    testWidgets('EstadoError: Reintentar dispara', (tester) async {
      var toques = 0;
      await tester.pumpWidget(_envolver(EstadoError(
          detalle: 'Fallo de lectura',
          onReintentar: () => toques++)));
      await tester.tap(find.text('Reintentar'));
      expect(toques, 1);
    });
  });

  group('banco · pantallas (sin dueño)', () {
    // Sin pumpAndSettle (la cabecera lo prohíbe en pantallas con
    // spinner): avanzar el tiempo falso agota los temporizadores
    // FFI pendientes (10 s) y la pantalla alcanza su estado
    // inicial estable, igual que antes hacía el asentamiento.
    Future<void> avanzarTiempo(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 11));
      }
    }

    testWidgets('Home: la cáscara de pilares — Mostrador por '
        'defecto y Clientes a un toque', (tester) async {
      // Viewport de teléfono real (420×800): la cáscara de
      // pilares con su Dock no vive en la superficie
      // 800×600 por defecto del tester (compuerta de campo
      // de Jc, 2026-11-11).
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
      await avanzarTiempo(tester);
      // En este entorno sin sesión, Home abre el diálogo de
      // «Cuenta no habilitada» (barrera modal, no descartable):
      // se acepta como haría el usuario y la barrera se retira.
      // Sin este paso ningún toque llega a la pantalla. El
      // diálogo llega por una lectura REAL asíncrona (permisos):
      // los pumps de tiempo falso no la hacen avanzar; runAsync
      // deja correr ~2 s reales y el diálogo aparece (medido).
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(seconds: 2));
      });
      await tester.pump(const Duration(milliseconds: 300));
      // Descarte determinista de los diálogos apilados
      // (permisos y «Lo nuevo»): cerrar las rutas hasta la
      // primera con el propio Navigator, sin hit-test (la
      // historia completa de por qué, en la versión 1.23 de
      // esta prueba, que fijaba los dos niveles jubilados).
      Future<void> descartarDialogos() async {
        for (var i = 0; i < 6; i++) {
          if (find.byType(AlertDialog).evaluate().isEmpty) break;
          Navigator.of(tester.element(find.byType(HomeScreen)))
              .popUntil((r) => r.isFirst);
          await tester.pump(const Duration(milliseconds: 400));
        }
      }

      await descartarDialogos();
      // 1.32: la cáscara nueva — barra de 4 pilares y Dock
      // del Mostrador; los niveles Hoy|Módulos ya no existen.
      expect(find.byKey(const ValueKey('marco-pilares')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('dock-cobrar')),
          findsOneWidget);
      expect(find.text('Módulos'), findsNothing);
      // El pilar Clientes nace al primer toque (IndexedStack
      // perezoso) y su pantalla queda montada.
      for (var intento = 0; intento < 3; intento++) {
        if (find.byType(AlertDialog).evaluate().isNotEmpty) {
          await descartarDialogos();
          continue;
        }
        if (find.byKey(const ValueKey('pilar-clientes'))
            .evaluate()
            .isNotEmpty) {
          break;
        }
        await tester.tap(
            find.byKey(const ValueKey('pilar-tab-clientes')));
        await tester.pump(const Duration(milliseconds: 600));
      }
      expect(find.byKey(const ValueKey('pilar-clientes')),
          findsOneWidget);
      // La rejilla de módulos jubilada no vuelve: ningún
      // GridView en la cáscara.
      expect(find.byType(GridView), findsNothing);
      // Drenaje REAL simétrico al de home_a_entregar: el
      // _cargarConfig de BuscarScreen (recién nacida en el
      // pilar) lee por FFI fuera de FakeAsync; sin esta
      // ventana su future sobrevive al test y revienta en
      // el siguiente («tras completar el test»).
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(seconds: 2));
      });
      await avanzarTiempo(tester);
    });

    testWidgets('Servicios: construye con título y estado de carga',
        (tester) async {
      // Sin pumpAndSettle: el spinner de carga anima para siempre
      // porque las lecturas FFI no resuelven bajo FakeAsync (ver
      // cabecera). Se afirma el estado inicial, no el cargado.
      await tester
          .pumpWidget(const MaterialApp(home: ServiciosScreen()));
      await tester.pump();
      expect(find.text('Servicios'), findsOneWidget);
      // 1.28 (M3-C6): la carga de Servicios ya no es un rótulo
      // con spinner: es el esqueleto espejo de la pantalla.
      expect(find.byType(SkeletonServicios), findsOneWidget);
      // E1-G3: la pantalla arranca el ciclo de sync y su
      // latido/barridos quedan pendientes en la zona
      // falsa al desmontar: drenaje entrelazado y
      // cancelación de barridos (patrón E1-G3).
      for (var i = 0; i < 40; i++) {
        final fase = SyncEngine.instance.currentStatus.phase;
        if (fase == SyncPhase.idle || fase == SyncPhase.error) {
          break;
        }
        await tester.runAsync(() =>
            Future<void>.delayed(const Duration(milliseconds: 300)));
        await tester.pump(const Duration(seconds: 10));
      }
      SyncEngine.instance.cancelarBarridosDiferidosParaTest();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('Dashboard: sin cifras, muestra el aviso de permisos',
        (tester) async {
      await tester
          .pumpWidget(const MaterialApp(home: DashboardScreen()));
      // E1-G3: la carga de permisos lee por FFI fuera de
      // FakeAsync: sin ventanas de tiempo REAL el future
      // no aterriza y la prueba se cuelga (10 min en la
      // línea base). Se entrelaza real/falso.
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 300));
        });
        await tester.pump(const Duration(seconds: 2));
      }
      await avanzarTiempo(tester);
      expect(find.textContaining('Cargando tus permisos'), findsOneWidget);
    });

    testWidgets('GymPedia: sin dueño muestra el aviso, no carga',
        (tester) async {
      // La rama sin dueño se devuelve antes de _cargar: no hay
      // EstadoCargando que afirmar, sino el aviso directo.
      await tester
          .pumpWidget(const MaterialApp(home: GympediaScreen()));
      await tester.pump();
      expect(find.text('Solo el dueño administra la GymPedia.'),
          findsOneWidget);
    });
  });
}
