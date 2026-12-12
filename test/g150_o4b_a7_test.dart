/// Tests dirigidos de la oleada 4B-A7 de Gestión 1.50
/// (piezas OBVIA del punto A7). Cada grupo nombra su pieza.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/carga_honesta.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/main.dart' as app;
import 'package:ironbody_gym/perfil.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ironbody_gym/ui/arranque_marca.dart';
import 'package:ironbody_gym/ui/carga_honesta_widgets.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/home.dart';
import 'package:ironbody_gym/ui/primitivas.dart';
import 'package:ironbody_gym/ui/transversales.dart';
import 'package:ironbody_gym/ui/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  group('A7a-13 · fuenteAislada (home)', () {
    test('una fuente buena devuelve su valor', () async {
      final v = await fuenteAislada(Future<int>.value(42), 'prueba');
      expect(v, 42);
    });

    test('una fuente que lanza llega como null, sin propagar', () async {
      final v = await fuenteAislada<int>(
          Future<int>.error(StateError('caída')), 'prueba');
      expect(v, isNull);
    });

    test('el aislamiento es por fuente: la caída no toca a las demás',
        () async {
      final res = await Future.wait([
        fuenteAislada(Future<int>.value(1), 'a'),
        fuenteAislada<int>(Future<int>.error('x'), 'b'),
        fuenteAislada(Future<int>.value(3), 'c'),
      ]);
      expect(res, [1, null, 3]);
    });
  });

  group('A7b-04 · pasoTrasSyncConTimeout (main)', () {
    test('un paso colgado no bloquea el gancho: la cota lo libera',
        () async {
      final nunca = Completer<void>(); // jamás completa
      final crono = Stopwatch()..start();
      await app.pasoTrasSyncConTimeout('colgado', nunca.future,
          cota: const Duration(milliseconds: 60));
      crono.stop();
      expect(crono.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('un paso que lanza tampoco escapa del gancho', () async {
      await app.pasoTrasSyncConTimeout(
          'lanza', Future<void>.error(StateError('x')),
          cota: const Duration(seconds: 5));
      // Llegar aquí sin excepción ES la aserción.
    });

    test('un paso sano corre y completa', () async {
      var corrio = false;
      await app.pasoTrasSyncConTimeout('sano', () async {
        corrio = true;
      }());
      expect(corrio, isTrue);
    });
  });

  group('A7b-16 · hayTrabajoSyncPendiente (predicado único)', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    setUp(() async {
      final dir = await getDatabasesPath();
      try {
        await File(p.join(dir, 'ironbody.db')).delete();
      } catch (_) {}
      await LocalDb.resetParaTest();
      await LocalDb.instance.db;
    });

    test('sin nada en ninguna cola: no hay trabajo', () async {
      expect(await app.hayTrabajoSyncPendiente(null), isFalse);
    });

    test(
        'un comprobante pendiente YA cuenta como trabajo '
        '(la cola que el one-off y el push al volver no miraban)',
        () async {
      final d = await LocalDb.instance.db;
      await d.insert('comprobantes_pago', {
        'comprobante_uuid': 'a7b16-1',
        'estado': 'pendiente',
        'creado_en': '2026-12-12T00:00:00',
      });
      expect(await app.hayTrabajoSyncPendiente(null), isTrue);
    });
  });

  group('A7c-20 · PilaVisitados con selección huérfana', () {
    testWidgets(
        'actual fuera de ids no revienta el IndexedStack: '
        'cae a la primera vista', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PilaVisitados(
            ids: const ['a', 'b'],
            actual: 'avisos', // huérfana: no está en ids
            visitados: const {'a', 'b'},
            prefijoKey: 'prueba',
            builder: (id) => Text('vista-$id'),
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('vista-a'), findsOneWidget);
    });
  });

  group('A7d-18 · errorBuilder de AvatarCliente y EstadoVacio', () {
    testWidgets(
        'AvatarCliente con foto inexistente cae a las iniciales',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AvatarCliente(
            nombre: 'Gabriel Pérez',
            foto: File('/ruta/que/no/existe/foto.jpg'),
          ),
        ),
      ));
      // La carga del fichero es E/S real: corre fuera del
      // FakeAsync para que el error llegue al errorBuilder.
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('GP'), findsOneWidget);
    });

    testWidgets(
        'EstadoVacio con asset ausente cae al medallón de icono',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: EstadoVacio(
            icono: Icons.inbox_rounded,
            titulo: 'Nada por aquí',
            ilustracion: 'assets/que_no_existe.webp',
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.inbox_rounded), findsOneWidget);
      expect(find.text('Nada por aquí'), findsOneWidget);
    });
  });

  group('A7d-21 · _lanzar atrapa el fallo de la acción', () {
    testWidgets(
        'una acción que lanza no escapa como error no '
        'controlado y el botón se rehabilita', (tester) async {
      var intentos = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: BotonPrimario(
            texto: 'Cobrar',
            accion: () async {
              intentos++;
              throw StateError('fallo de la acción');
            },
          ),
        ),
      ));
      await tester.tap(find.text('Cobrar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      expect(intentos, 1);
      // El botón volvió a habilitarse: un segundo toque
      // vuelve a lanzar la acción.
      await tester.tap(find.text('Cobrar'));
      await tester.pump();
      expect(intentos, 2);
      expect(tester.takeException(), isNull);
    });
  });

  group('A7d-23 · SelectorMes endurecido', () {
    testWidgets('un prefijo corrupto no revienta las flechas',
        (tester) async {
      String? recibido;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SelectorMes(
            pref: 'basura',
            prefMaximo: '2026-12',
            onCambio: (p) => recibido = p,
          ),
        ),
      ));
      await tester.tap(find.byTooltip('Mes anterior'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(recibido, 'basura'); // sin movimiento, sin crash
    });

    testWidgets('el año se compone siempre a 4 dígitos',
        (tester) async {
      String? recibido;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SelectorMes(
            pref: '0999-12',
            prefMaximo: '2026-12',
            onCambio: (p) => recibido = p,
          ),
        ),
      ));
      await tester.tap(find.byTooltip('Mes siguiente'));
      await tester.pump();
      expect(recibido, '1000-01');
    });
  });

  group('A7d-24 · CampoFecha con valor fuera de rango', () {
    testWidgets(
        'el selector abre en la frontera en vez de reventar '
        'la aserción de showDatePicker', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: CampoFecha(
            valor: DateTime(1900, 5, 4),
            primera: DateTime(1930),
            ultima: DateTime(2100),
            onCambio: (_) {},
          ),
        ),
      ));
      await tester.tap(find.byType(TextFormField));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(find.byType(DatePickerDialog), findsOneWidget);
    });
  });

  group('A7d-25 · duraciones a prueba de saltos de reloj', () {
    tearDown(() => fijarRelojAvisosParaTest(null));

    test('una antigüedad negativa se blinda a cero', () {
      final ahora = DateTime(2026, 12, 12, 12);
      fijarRelojAvisosParaTest(() => ahora);
      // El aviso «nació» en el futuro según el reloj: el
      // reloj saltó atrás entre su registro y esta lectura.
      final desdeFuturo = ahora.add(const Duration(seconds: 30));
      expect(antiguedadAvisoDesde(desdeFuturo), Duration.zero);
    });

    test('una antigüedad normal se mide igual que siempre', () {
      final ahora = DateTime(2026, 12, 12, 12);
      fijarRelojAvisosParaTest(() => ahora);
      final desde = ahora.subtract(const Duration(seconds: 5));
      expect(antiguedadAvisoDesde(desde),
          const Duration(seconds: 5));
    });

    test('la ventana de FadeEntrada nace activa al reiniciar',
        () {
      FadeEntrada.reiniciarVentana();
      expect(FadeEntrada.ventanaActiva, isTrue);
    });
  });

  group('A7d-26 · truncarResumen defensiva', () {
    test('max <= 0 no lanza RangeError: devuelve vacío', () {
      expect(truncarResumen('Proteína', 0), '');
      expect(truncarResumen('Proteína', -3), '');
    });

    test('el camino feliz no cambia', () {
      expect(truncarResumen('Corto', 10), 'Corto');
      expect(truncarResumen('Un nombre muy largo', 6), 'Un no…');
    });

    test('no parte un emoji (corte por grafemas)', () {
      final r = truncarResumen('💪💪💪💪💪', 3);
      expect(r, '💪💪…');
    });
  });

  group('A7e-11 · distintivo elegido de FilaPersona', () {
    testWidgets('se pinta el de mayor prioridad, no el primero',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: FilaPersona(
            nombre: 'Ana',
            distintivos: [
              DistintivoFila(
                  texto: 'Secundario',
                  icono: Icons.info_outline_rounded,
                  prioridad: PrioridadDistintivo.secundario),
              DistintivoFila(
                  texto: 'Bloqueante',
                  icono: Icons.block_rounded,
                  prioridad: PrioridadDistintivo.bloqueante),
            ],
          ),
        ),
      ));
      await tester.pump();
      expect(find.text('Bloqueante'), findsOneWidget);
      expect(find.text('Secundario'), findsNothing);
    });

    testWidgets('ante empate de prioridad manda el primero',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: FilaPersona(
            nombre: 'Ana',
            distintivos: [
              DistintivoFila(
                  texto: 'Primero',
                  icono: Icons.info_outline_rounded,
                  prioridad: PrioridadDistintivo.pendiente),
              DistintivoFila(
                  texto: 'Segundo',
                  icono: Icons.info_outline_rounded,
                  prioridad: PrioridadDistintivo.pendiente),
            ],
          ),
        ),
      ));
      await tester.pump();
      expect(find.text('Primero'), findsOneWidget);
      expect(find.text('Segundo'), findsNothing);
    });
  });

  group('A7e-17 · elasticidad con letra grande', () {
    test('el delegado de cabecera escala con suelo 40/44', () {
      const d1 = DelegadoCabeceraPegajosa(titulo: 'X');
      expect(d1.minExtent, 40);
      expect(d1.maxExtent, 44);
      const d2 =
          DelegadoCabeceraPegajosa(titulo: 'X', escalaTexto: 1.5);
      expect(d2.minExtent, 60);
      expect(d2.maxExtent, 66);
      // Por debajo de 1.0 manda el suelo, no se encoge.
      const d3 =
          DelegadoCabeceraPegajosa(titulo: 'X', escalaTexto: 0.8);
      expect(d3.minExtent, 40);
      expect(d3.maxExtent, 44);
    });

    testWidgets('el «Cobrar» de FilaPersona no desborda a 2x',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
              textScaler: TextScaler.linear(2.0)),
          child: Scaffold(
            body: FilaPersona(
              nombre: 'Ana',
              onCobrar: () {},
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Cobrar'), findsOneWidget);
    });
  });

  group('A7e-18 · DeslizarConfirmar ante gesto cancelado', () {
    testWidgets(
        'un arrastre cancelado a mitad rebota y NO confirma',
        (tester) async {
      var confirmaciones = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: DeslizarConfirmar(
                texto: 'Desliza para confirmar',
                habilitado: true,
                onConfirmar: () => confirmaciones++,
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      final pulgar = find.byKey(const ValueKey('deslizar-pulgar'));
      expect(pulgar, findsOneWidget);
      final dxInicial = tester.getCenter(pulgar).dx;
      final gesto =
          await tester.startGesture(tester.getCenter(pulgar));
      await gesto.moveBy(const Offset(80, 0));
      await tester.pump();
      // A mitad de arrastre el pulgar siguió al dedo.
      expect(tester.getCenter(pulgar).dx, greaterThan(dxInicial + 40));
      await gesto.cancel();
      // El rebote elástico necesita sus frames.
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
      expect(confirmaciones, 0);
      // El pulgar volvió a su posición inicial.
      expect(tester.getCenter(pulgar).dx,
          closeTo(dxInicial, 1.0));
    });
  });

  group('A7e-19 · giro de sync con «reducir movimiento»', () {
    testWidgets(
        'IconoSyncCabecera no monta RotationTransition con '
        'el movimiento reducido aunque la fase sea de subida',
        (tester) async {
      // Broadcast: el widget escucha el flujo dos veces
      // (su listener de giro y el StreamBuilder).
      final flujo = StreamController<SyncStatus>.broadcast();
      addTearDown(flujo.close);
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: IconoSyncCabecera(
              onTap: () {},
              flujo: flujo.stream,
              estadoInicial:
                  const SyncStatus(phase: SyncPhase.idle),
            ),
          ),
        ),
      ));
      await tester.pump();
      flujo.add(const SyncStatus(phase: SyncPhase.uploading));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      // El icono de sync está, pero SIN RotationTransition
      // ancestro: el giro no se montó con el ajuste activo.
      expect(find.byIcon(Icons.sync_rounded), findsOneWidget);
      expect(
          find.ancestor(
              of: find.byIcon(Icons.sync_rounded),
              matching: find.byType(RotationTransition)),
          findsNothing);
    });
  });

  group('A7e-20 · AvatarPersona con foto que falla', () {
    testWidgets('la decodificación fallida cae a las iniciales',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AvatarPersona(
            nombre: 'Ana Díaz',
            foto: FileImage(File('/ruta/que/no/existe/avatar.jpg')),
          ),
        ),
      ));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('AD'), findsOneWidget);
    });
  });

  group('A7e-21 · copiar con el portapapeles roto', () {
    testWidgets(
        'un fallo de Clipboard.setData se avisa y no se '
        'propaga al llamador', (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform,
          (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'error', message: 'sin canal');
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(
          SystemChannels.platform, null));
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(builder: (c) {
            ctx = c;
            return const SizedBox.shrink();
          }),
        ),
      ));
      await copiar(ctx, '9224 0699');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      expect(find.text('No se pudo copiar'), findsOneWidget);
    });
  });

  group('A7f-11 · presencia explícita en EstadoFuente', () {
    final hora = DateTime(2026, 12, 12, 10);

    test('un null VERIFICADO de un T nullable es dato', () {
      final e = EstadoFuente<double?>.datos(null, verificadoEn: hora);
      expect(e.tieneDato, isTrue);
      expect(e.valor, isNull);
      expect(e.verificada, isTrue);
    });

    test('sin dato pasado no hay presencia (el centinela)', () {
      final e = EstadoFuente<double?>.cargando();
      expect(e.tieneDato, isFalse);
      final conNulo =
          EstadoFuente<double?>.cargando(ultimoBueno: null);
      expect(conNulo.tieneDato, isTrue);
    });

    test('la presencia sobrevive a recarga y a error', () {
      final e = EstadoFuente<double?>.datos(null, verificadoEn: hora);
      expect(e.aCargando().tieneDato, isTrue);
      expect(e.aError(StateError('x'), hora).tieneDato, isTrue);
    });

    test('CargadorFuente con lectura null queda en datos',
        () async {
      final c = CargadorFuente<double?>(reloj: () => hora);
      final dejo = await c.cargar(() async => null);
      expect(dejo, isTrue);
      expect(c.estado.tieneDato, isTrue);
      expect(c.estado.verificada, isTrue);
    });

    testWidgets(
        'VistaFuente pinta conDatos con un null verificado, '
        'no «Cargando…»', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: VistaFuente<double?>(
            estado:
                EstadoFuente<double?>.datos(null, verificadoEn: hora),
            conDatos: (v) =>
                Text(v == null ? 'sin precio base' : 'con precio'),
          ),
        ),
      ));
      await tester.pump();
      expect(find.text('sin precio base'), findsOneWidget);
      expect(find.text('Cargando…'), findsNothing);
    });
  });

  group('A7f-12 · fontScale acotada al leer', () {
    test('un valor legado fuera de rango se acota a 1.3', () async {
      SharedPreferences.setMockInitialValues({'tamano_letra': 2.0});
      expect(await PerfilService.instance.getTamanoLetra(), 1.3);
      await ThemeController.load();
      expect(ThemeController.fontScale.value, 1.3);
    });

    test('un valor legado bajo se acota a 0.85', () async {
      SharedPreferences.setMockInitialValues({'tamano_letra': 0.5});
      expect(await PerfilService.instance.getTamanoLetra(), 0.85);
      await ThemeController.load();
      expect(ThemeController.fontScale.value, 0.85);
    });
  });

  group('A7f-13 · ciclo desde el tema visible', () {
    test(
        'con Modo Sol activo y mode=system, el ciclo va a '
        'oscuro (no claro→claro)', () async {
      SharedPreferences.setMockInitialValues({});
      ThemeController.mode.value = ThemeMode.system;
      ThemeController.modoSol.value = true;
      await ThemeController.ciclo();
      expect(ThemeController.mode.value, ThemeMode.dark);
      expect(ThemeController.modoSol.value, isFalse);
    });

    test('sin Sol, el ciclo histórico no cambia', () async {
      SharedPreferences.setMockInitialValues({});
      ThemeController.modoSol.value = false;
      ThemeController.mode.value = ThemeMode.system;
      await ThemeController.ciclo();
      expect(ThemeController.mode.value, ThemeMode.light);
    });
  });

  group('A7f-15 · velo de arranque con red de seguridad', () {
    testWidgets(
        'la capa se retira sola (fundido + plazo) y la '
        'pantalla de debajo queda tocable', (tester) async {
      var toques = 0;
      await tester.pumpWidget(MaterialApp(
        home: EnvoltorioArranqueMarca(
          child: Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => toques++,
                child: const Text('Entrar'),
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      // Marca visible: la capa absorbe los toques (se
      // acota al envoltorio: el árbol trae otros
      // AbsorbPointer ajenos).
      final capaVelo = find.descendant(
          of: find.byType(EnvoltorioArranqueMarca),
          matching: find.byType(AbsorbPointer));
      expect(capaVelo, findsOneWidget);
      // Pausa de marca (450 ms) → fundido (250 ms) → onEnd
      // retira; el plazo de seguridad (500 ms) es la red.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(capaVelo, findsNothing);
      await tester.tap(find.text('Entrar'));
      await tester.pump();
      expect(toques, 1);
    });
  });
}
