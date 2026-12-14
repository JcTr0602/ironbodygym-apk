/// Recogida sin pendiente (campo 2026-11-20) — la recogida
/// adelantada no tenía puerta en las superficies de dinero
/// del dueño cuando el entrenador no debía nada:
///
/// - La hoja «Liquidar Arqueo» (pestaña Caja) rechazaba en
///   su modo C1 todo monto por encima del pendiente del
///   libro, llamaba al libro SIN la marca anticipada y su
///   deslizar nacía deshabilitado con esperado 0.
/// - «Caja de hoy» solo ofrecía el botón de recogida en la
///   tarjeta de un entrenador CON pendiente.
///
/// Qué fija esta batería:
/// - A1: con arqueo y libro en cero, la hoja abre en el
///   modo C1 y registra el monto tecleado CON la marca
///   anticipada (la op y el libro ya la soportaban; era la
///   hoja la que no la pedía).
/// - A2: con pendiente parcial, un monto MAYOR que el
///   pendiente se registra igual (el exceso queda como
///   recogido sin aplicar), sin el rechazo de antes.
/// - A3: regresión — el modo Cierre sigue sin poder
///   liquidar con esperado 0.
/// - B: la costura del roster con pendiente cero en dos
///   mitades (diálogos en zona de widgets, registro real
///   en zona real, con el porqué en el propio test): el
///   roster lista a quien no debe nada, el diálogo abre
///   con «Pendiente visible: 0 CUP», y el registro queda
///   en el libro como resto con la op marcada anticipada.
///   Es el flujo que comparten la pestaña Caja y «Caja de
///   hoy» desde este carril (ambas llaman al mismo
///   helper, registrarRecogidaDesdeRoster).
/// - C: «Caja de hoy» sin pendientes enseña la puerta
///   general «Registrar recogida…»; con tarjetas, no (cada
///   tarjeta ya trae la suya).
///
/// La capa de datos (resto, marca, neteo de pagos tardíos)
/// ya la fijan recogida_137_test (E1/E2) y, en el
/// servidor, test_recogida_anticipada.py: aquí no se
/// duplica, se fija la PUERTA.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque2_resto.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/ui/admin_secciones.dart';
import 'package:ironbody_gym/ui/hoja_liquidar_arqueo.dart';
import 'package:ironbody_gym/ui/pilar_negocio.dart';
import 'package:ironbody_gym/ui/recogida.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// ---------------------------------------------------------------------------
// A · La hoja «Liquidar Arqueo» con falsas configurables.
// ---------------------------------------------------------------------------

class _Falsas {
  final double arqueoCup;
  final double deltaC1;
  _Falsas({this.arqueoCup = 0, this.deltaC1 = 0});

  int llamadasCrear = 0;
  int llamadasRegistrar = 0;
  double? entregadoRegistrar;
  bool? anticipadaRegistrar;
  String? monedaRegistrar;

  Future<({double cup, double usd})> pendienteArqueo(int tid) async =>
      (cup: arqueoCup, usd: 0.0);

  // 1.39 (Argón H-07): la costura lee el delta POR
  // MONEDA; el libro de esta falsa es solo CUP.
  Future<double> pendienteDeltaC1(int tid, String moneda) async =>
      moneda == 'USD' ? 0.0 : deltaC1;

  Future<Map<String, List<int>>> idsPendiente(
          int tid, String moneda) async =>
      {
        'pagos': [1]
      };

  Future<String> crear({
    required int entrenadorTelegramId,
    required String entrenadorNombre,
    required double montoEsperado,
    required double montoEntregado,
    required Map<String, List<int>> opIds,
    required String moneda,
    String? nota,
    bool abrirExpediente = false,
    String? explicacionExpediente,
  }) async {
    llamadasCrear++;
    return 'liq-falsa-1';
  }

  Future<String> registrar({
    required int entrenadorTelegramId,
    required double montoEntregado,
    required int autorDuenoId,
    bool permitirAnticipada = false,
    // 1.39 (Argón H-07): la costura declara la moneda
    // de la recogida; esta falsa la acepta y la guarda.
    String moneda = 'CUP',
  }) async {
    llamadasRegistrar++;
    entregadoRegistrar = montoEntregado;
    anticipadaRegistrar = permitirAnticipada;
    monedaRegistrar = moneda;
    return 'uuid-entrega-falsa';
  }
}


Future<void> _esperarSyncInactivo() async {
  final done = Completer<void>();
  Timer? t;
  late StreamSubscription<SyncStatus> sub;
  void armar() {
    t?.cancel();
    t = Timer(const Duration(milliseconds: 700), () {
      if (!done.isCompleted) done.complete();
    });
  }

  sub = SyncEngine.instance.statusStream.listen((_) => armar());
  armar();
  await done.future;
  await sub.cancel();
  t?.cancel();
}


// ---------------------------------------------------------------------------
// B · Arnés FFI + sesión de dueño de mentira (el de
// recogida_137_ui_test).
// ---------------------------------------------------------------------------

String _jwtFalso(String email, int telegramId) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000ee',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesionDueno() async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso('jctr0602@ironbody.gym', 735772141),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000ee',
      'aud': 'authenticated',
      'email': 'jctr0602@ironbody.gym',
      'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

Future<void> _bdVacia() async {
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  try {
    await File(p.join(dir, 'ironbody.db')).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  for (final t in [
    'pagos',
    'pagos_diarios',
    'ventas_suplementos',
    'servicio_ventas',
    'ops_queue',
    'gastos',
    'liquidaciones_caja',
    'entregas_efectivo',
    'espejo_entregas_efectivo',
  ]) {
    await db.delete(t);
  }
  await db.delete('meta', where: 'k = ?', whereArgs: ['usuarios_apk']);
  await _fijarSesionDueno();
}

/// ARGON-138: limpieza entre tests SIN resetParaTest,
/// para las zonas que van DESPUÉS del registro real de
/// la zona B: cerrar la BD mataría el ciclo de sync en
/// segundo plano aún en vuelo y su latido tardío
/// reventaría contra la BD cerrada dentro del test
/// siguiente (la misma trampa que recogida_137_test
/// documenta en su _limpiar). Se borran las filas y se
/// replanta la sesión, sin tocar el archivo.
Future<void> _limpiarSinReset() async {
  SharedPreferences.setMockInitialValues({});
  final db = await LocalDb.instance.db;
  for (final t in [
    'pagos',
    'pagos_diarios',
    'ventas_suplementos',
    'servicio_ventas',
    'ops_queue',
    'gastos',
    'liquidaciones_caja',
    'entregas_efectivo',
    'espejo_entregas_efectivo',
  ]) {
    await db.delete(t);
  }
  await db.delete('meta', where: 'k = ?', whereArgs: ['usuarios_apk']);
  await _fijarSesionDueno();
}

Future<void> _pumpReal(WidgetTester tester, {int vueltas = 10}) async {
  await tester.runAsync(() async {
    for (var i = 0; i < vueltas; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 16));
    }
  });
}

/// FIX-TIMERS (1.48): drenaje FUERTE para la recarga que
/// SeccionCobrosScreen lanza tras cada acción (la de
/// initState se drena con _pumpReal, pero la recarga tras un
/// toque encadena las ~15 lecturas de cargarCajaDia contra
/// la BD ffi y 10 vueltas no bastan: el temporizador de
/// candado de sqflite quedaba pendiente al cerrar). Se
/// alternan ventanas runAsync y pumps FUERA de runAsync
/// (el patrón de _drenar de argon_m2_01), 40 vueltas.
Future<void> _drenarCargaCaja(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _esperarTexto(WidgetTester tester, String texto) async {
  for (var i = 0; i < 25 && find.text(texto).evaluate().isEmpty; i++) {
    await _pumpReal(tester, vueltas: 4);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    // E1-G3: el motor de sync habla SIEMPRE con la URL
    // real de AppConfig (no con la del cliente Supabase
    // de mentira): sin redirección, los empujes de este
    // arnés pegaban contra el servidor real con el JWT
    // falso y la respuesta 4xx de hoy marcaba las ops
    // 'rechazada' y revertía el libro local a mitad de
    // prueba (la anticipada de la zona D desaparecía).
    // Se redirige el host real a un puerto muerto: todo
    // empuje falla por TRANSPORTE, como sin conexión.
    HttpOverrides.global = _RedirigirSupabase(9);
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
  });

  group('A · HojaLiquidarArqueo', () {
    Future<void> abrirHoja(WidgetTester tester, _Falsas f,
        List<ResultadoHojaArqueo?> caja) async {
      // 1.50: la hoja creció (modos + pad + deslizador) y a
      // 420×800 el pad y el pulgar quedan bajo el borde —
      // los toques caían fuera y el registro nunca se
      // disparaba. Superficie alta de teléfono real para
      // que todo el flujo quepa sin scroll de la hoja.
      tester.view.physicalSize = const Size(420, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: FilledButton(
                onPressed: () async {
                  caja[0] = await mostrarHojaLiquidarArqueo(
                    ctx,
                    telegramId: 111,
                    nombre: 'Entrenador',
                    pendienteArqueoFn: f.pendienteArqueo,
                    pendienteDeltaC1Fn: f.pendienteDeltaC1,
                    idsPendienteArqueoFn: f.idsPendiente,
                    crearLiquidacionFn: f.crear,
                    registrarEntregaFn: f.registrar,
                  );
                },
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('abrir'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    Future<void> teclear(WidgetTester tester, String digitos) async {
      for (final d in digitos.split('')) {
        await tester.tap(find.byKey(ValueKey('pad-$d')));
        await tester.pump();
      }
    }

    Future<void> deslizar(WidgetTester tester) async {
      await tester.ensureVisible(
          find.byKey(const ValueKey('deslizar-pulgar')));
      await tester.pump();
      await tester.drag(find.byKey(const ValueKey('deslizar-pulgar')),
          const Offset(500, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    testWidgets(
        'A1: todo en cero — abre en C1 y registra con marca anticipada',
        (tester) async {
      final f = _Falsas(arqueoCup: 0, deltaC1: 0);
      final caja = <ResultadoHojaArqueo?>[null];
      await abrirHoja(tester, f, caja);
      // Sin nada que cerrar, el modo vivo es el C1 y la
      // hoja lo dice: no debe nada, pero se puede registrar.
      expect(find.textContaining('no debe nada ahora'),
          findsOneWidget);
      await teclear(tester, '5000');
      await deslizar(tester);
      // DIN2-1-06 (1.49): el exceso sobre el pendiente
      // fresco (5000 sobre 0) pide la confirmación
      // específica de recogida anticipada ANTES de
      // registrar — la hoja sigue abierta tras el diálogo.
      await tester.pumpAndSettle();
      expect(find.text('Recogida anticipada'), findsOneWidget);
      await tester.tap(find.text('Sí, es anticipada'));
      await tester.pumpAndSettle();
      expect(find.byType(HojaLiquidarArqueo), findsNothing,
          reason: 'la hoja se cierra al registrar la entrega');
      expect(f.llamadasRegistrar, 1);
      expect(f.entregadoRegistrar, 5000);
      expect(f.anticipadaRegistrar, isTrue,
          reason: 'el modo C1 pide la marca anticipada');
      expect(f.llamadasCrear, 0);
      final r = caja[0];
      expect(r, isNotNull);
      expect(r!.modo, ModoHojaArqueo.entregaC1);
      expect(r.entregado, 5000);
    });

    testWidgets(
        'A2: monto mayor que el pendiente parcial se registra igual',
        (tester) async {
      final f = _Falsas(arqueoCup: 1000, deltaC1: 1000);
      final caja = <ResultadoHojaArqueo?>[null];
      await abrirHoja(tester, f, caja);
      await tester.tap(find.text('Entrega C1'));
      await tester.pump();
      // La transición del AnimatedSwitcher deja unos
      // instantes los dos modos en el árbol (dos teclados):
      // se espera a que asiente antes de teclear.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      // El contado nace sembrado con el pendiente (1000):
      // se limpia y se teclea 1500 — antes, rechazo.
      await tester.tap(find.byKey(const ValueKey('pad-C')));
      await tester.pump();
      await teclear(tester, '1500');
      expect(find.textContaining('queda como recogido sin aplicar'),
          findsOneWidget);
      await deslizar(tester);
      // DIN2-1-06 (1.49): 1500 sobre un pendiente de 1000
      // pide la confirmación de anticipada; confirmada,
      // el registro sigue (ya no aborta como antes).
      await tester.pumpAndSettle();
      expect(find.text('Recogida anticipada'), findsOneWidget);
      await tester.tap(find.text('Sí, es anticipada'));
      await tester.pumpAndSettle();
      expect(find.byType(HojaLiquidarArqueo), findsNothing,
          reason: 'registrar por encima del pendiente ya no aborta');
      expect(f.llamadasRegistrar, 1);
      expect(f.entregadoRegistrar, 1500);
      expect(f.anticipadaRegistrar, isTrue);
      expect(f.llamadasCrear, 0);
    });

    testWidgets(
        'A3: regresión — el modo Cierre con esperado 0 no liquida',
        (tester) async {
      final f = _Falsas(arqueoCup: 0, deltaC1: 0);
      final caja = <ResultadoHojaArqueo?>[null];
      await abrirHoja(tester, f, caja);
      await tester.tap(find.text('Cierre'));
      await tester.pump();
      await deslizar(tester);
      expect(find.byType(HojaLiquidarArqueo), findsOneWidget,
          reason: 'sin esperado no hay liquidación de cierre');
      expect(f.llamadasCrear, 0);
      expect(f.llamadasRegistrar, 0);
    });
  });

  group('B · flujo del roster con pendiente cero', () {
    // La costura se fija en dos mitades, con el arnés de
    // la casa para cada zona: los diálogos viven en la
    // zona de widgets (sin registrar: un registro lanzado
    // desde ahí deja el ciclo de sync en segundo plano
    // aparcado en demoras del reloj falso y su latido
    // quedaría pendiente al cerrar), y el registro real
    // se llama en zona real, como en recogida_137_test /
    // recogida_137_ui_test («solo recogida»), donde el
    // ciclo completa y suelta su lock.
    testWidgets(
        'selector y diálogo con pendiente cero + registro real al libro',
        (tester) async {
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await _bdVacia();
        await LocalDb.instance.setMeta(
          'usuarios_apk',
          jsonEncode([
            {
              'telegram_id': 222222,
              'nombre': 'Gabriel',
              'username': 'gabriel',
              'rol': 'entrenador',
            },
          ]),
        );
      });
      bool? resultado;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                resultado = await registrarRecogidaDesdeRoster(ctx);
              },
              child: const Text('abrir'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('abrir'));
      await _pumpReal(tester, vueltas: 12);
      await _esperarTexto(tester, 'Gabriel');
      expect(find.text('Sin pendiente'), findsOneWidget,
          reason: 'el roster lista también a quien no debe nada');
      await tester.tap(find.text('Gabriel'));
      await _pumpReal(tester, vueltas: 8);
      await _esperarTexto(tester, 'Pendiente visible: 0 CUP');
      expect(find.text('Pendiente visible: 0 CUP'), findsOneWidget,
          reason: 'el diálogo abre también con el pendiente en cero');
      // Se cancela SIN registrar (ver la nota de la zona):
      // el registro de verdad va en la mitad real de abajo.
      await tester.tap(find.text('Cancelar'));
      await _pumpReal(tester, vueltas: 6);
      expect(resultado, isFalse);
      await tester.runAsync(() async {
        await registrarEntregaEfectivo(
          entrenadorTelegramId: 222222,
          montoEntregado: 5000,
          autorDuenoId: 735772141,
          permitirAnticipada: true,
        );
        final db = await LocalDb.instance.db;
        final filas = await db.query('entregas_efectivo');
        expect(filas.length, 1);
        expect((filas.first['resto_sin_ids'] as num).toDouble(),
            5000,
            reason: 'sin pagos, la recogida entera es resto');
        final ops = await db.query('ops_queue',
            where: 'tipo = ?',
            whereArgs: ['liquidar_entrega_efectivo']);
        expect(ops.length, 1);
        expect('${ops.first['payload']}',
            contains('"anticipada":true'),
            reason: 'la op viaja con la marca que el servidor '
                'necesita para saltar solo el tope de pendiente');
        await _esperarSyncInactivo();
      });
    });
  });

  // FIX-TIMERS (1.48): los 4 tests de este grupo C cerraban
  // con «A Timer is still pending» de sqflite. Causa probada
  // (pila del fallo, corrida aislada 2026-12-10): NO es un
  // defecto del código — P-GES-25 hizo que
  // SeccionCobrosScreen lance en initState la carga REAL
  // cargarCajaDia() → LocalDb.pagosAnuladosEnCola()
  // (localdb.dart:6383 ← caja_dia.dart:450 ←
  // admin_secciones.dart:196); esa query es una lectura
  // simple, esperada y finita, y en producción (zona real)
  // termina en milisegundos y sqflite cancela su temporizador
  // interno de candado (txnSynchronized, 10 s). En la zona
  // FakeAsync de testWidgets, sin ventanas runAsync el
  // trabajo ffi no avanza y el temporizador del candado
  // queda pendiente al cerrar el test. Es un artefacto de
  // test: este grupo montaba la pantalla solo con falsas
  // síncronas y pumpAndSettle, sin drenar la carga real que
  // la pantalla trae desde 1.48. Corrección: drenar con
  // _pumpReal (la ventana runAsync de la casa, ya usada por
  // los grupos B/D/E de este mismo archivo) tras montar y
  // tras cada toque que relanza la carga — sin tocar ni una
  // aserción.
  group('C · Caja de hoy sin pendientes', () {
    Widget pantalla(
        {required List<Map<String, dynamic>> pend,
        required void Function() alRegistrarGeneral,
        List<({int telegramId, String nombre, double monto})>
            Function()? getSinAplicar,
        Future<void> Function()? onGeneralAsync}) {
      return MaterialApp(
        home: SeccionCobrosScreen(
          getCaja: () => {'efectivo': 0.0, 'transferencia': 0.0},
          getGastosHoy: () => 0,
          getPend: () => pend,
          onConfirmarEntrega: (
              {int? trainerId, required String nombre}) async {},
          onRegistrarRecogida: (
              {int? trainerId,
              required String nombre,
              required double pendiente}) async {},
          onIr: (w) async {},
          onRegistrarRecogidaGeneral: onGeneralAsync ??
              () async {
                alRegistrarGeneral();
              },
          getSinAplicar: getSinAplicar,
        ),
      );
    }

    testWidgets('sin tarjetas: la puerta general existe y llama',
        (tester) async {
      var llamados = 0;
      await tester.pumpWidget(pantalla(
          pend: const [], alRegistrarGeneral: () => llamados++));
      // FIX-TIMERS: drenar la carga real de la pantalla
      // (cargarCajaDia de initState) antes de asertar.
      await _pumpReal(tester);
      await tester.pumpAndSettle();
      expect(find.text('Nada pendiente. Todo cuadrado.'),
          findsOneWidget);
      expect(find.text('Registrar recogida…'), findsOneWidget);
      await tester.tap(find.text('Registrar recogida…'));
      // El toque relanza la carga (refresco de la puerta
      // general): drenarla también antes de cerrar.
      await _drenarCargaCaja(tester);
      await tester.pumpAndSettle();
      expect(llamados, 1);
    });

    // 1.39 (Argón H-06) — este test decía lo contrario
    // («la puerta general no se duplica» → findsNothing)
    // y fijaba el defecto como si fuera diseño: la
    // puerta general es el selector de ROSTER, la única
    // puerta del entrenador EN CERO (sin tarjeta en la
    // lista). Si solo nace con la lista vacía, en cuanto
    // OTRO entrenador tiene pendiente, el que está en
    // cero queda inalcanzable desde «Caja de hoy» — en
    // el pilar Negocio la misma puerta está siempre. No
    // duplica la recogida de la fila: aquella registra
    // para ESE entrenador con SU monto ya puesto.
    testWidgets('con tarjetas: la puerta general sigue '
        'visible (H-06)', (tester) async {
      await tester.pumpWidget(pantalla(
        pend: [
          {'id': 111, 'nombre': 'Gabriel', 'n': 2, 'total': 500.0},
        ],
        alRegistrarGeneral: () {},
      ));
      await _pumpReal(tester); // FIX-TIMERS: drenar cargarCajaDia
      await tester.pumpAndSettle();
      // INTEGRACIÓN 1.48 R2 (contrato actualizado a lo
      // adjudicado en F2D-26, ADJ_F2_A4): el botón de la
      // fila ya no repite el monto («Recogida 500 CUP») —
      // el monto vive una sola vez en el subtítulo de la
      // fila y el botón nombra a la persona.
      expect(find.text('Recogida de Gabriel'), findsOneWidget,
          reason: 'la fila trae su propia recogida, con el '
              'nombre del entrenador (F2D-26)');
      expect(find.text('Registrar recogida…'), findsOneWidget,
          reason: 'la puerta general (roster completo) '
              'vive también con pendientes ajenos: es la '
              'única puerta del entrenador en cero');
    });

    // ARGON-138 P3-A1: con la lista de pendientes vacía,
    // lo recogido sin aplicar se nombra con su monto —
    // «Todo cuadrado» ya no es la única foto.
    testWidgets(
        'sin tarjetas pero con recogido sin aplicar: el monto se ve',
        (tester) async {
      await tester.pumpWidget(pantalla(
        pend: const [],
        alRegistrarGeneral: () {},
        getSinAplicar: () => [
          (telegramId: 222, nombre: 'Gabriel', monto: 5000.0),
        ],
      ));
      await _pumpReal(tester); // FIX-TIMERS: drenar cargarCajaDia
      await tester.pumpAndSettle();
      // FIX-TIMERS / contrato P-GES-17 (1.48, commit
      // 813e0f6e): con recogido sin aplicar, el titular de
      // éxito «Nada pendiente. Todo cuadrado.» NO se pinta —
      // lo adjudicado es el panel de aviso «Hay recogido sin
      // aplicar: no está todo cuadrado.». La expectativa
      // vieja (P3-A1) fijaba el titular de éxito junto al
      // monto y quedó stale al integrar P-GES-17; se alinea
      // al contrato adjudicado sin tocar la aserción del
      // monto, que es el objeto de P3-A1.
      expect(find.text('Nada pendiente. Todo cuadrado.'),
          findsNothing);
      expect(
          find.text('Hay recogido sin aplicar: no está '
              'todo cuadrado.'),
          findsOneWidget);
      expect(find.text('Gabriel'), findsWidgets);
      expect(
          find.text('Recogido sin aplicar: 5.000 CUP'), findsOneWidget,
          reason: 'la anticipada registrada no desaparece '
              'de «Caja de hoy» (ARGON-138 P3-A1)');
    });

    // ARGON-138 P3-M1: la puerta general corre con la
    // guarda de la pantalla: un doble toque mientras el
    // registro está en curso no llama dos veces.
    testWidgets('doble toque en la puerta general: una sola llamada',
        (tester) async {
      var llamados = 0;
      final compuerta = Completer<void>();
      await tester.pumpWidget(pantalla(
        pend: const [],
        alRegistrarGeneral: () {},
        onGeneralAsync: () async {
          llamados++;
          await compuerta.future;
        },
      ));
      await _pumpReal(tester); // FIX-TIMERS: drenar cargarCajaDia
      await tester.pumpAndSettle();
      await tester.tap(find.text('Registrar recogida…'));
      await tester.pump();
      await tester.tap(find.text('Registrar recogida…'),
          warnIfMissed: false);
      await tester.pump();
      expect(llamados, 1,
          reason: 'la guarda _operandoCobros de la pantalla '
              'también cubre la puerta general');
      compuerta.complete();
      // FIX-TIMERS: al completar, la pantalla relanza la
      // carga real; drenarla antes de cerrar el test.
      await _drenarCargaCaja(tester);
      await tester.pumpAndSettle();
      expect(llamados, 1);
    });
  });

  // ARGON-138 P3-A1 (selector y diálogo) + P3-M2 (texto
  // del exceso): con la anticipada YA registrada, el
  // selector la nombra en la fila y el diálogo la repite
  // — registrar otra es una decisión informada.
  group('D · la anticipada ya registrada se ve al registrar otra',
      () {
    test('subtítulo del selector (puro)', () {
      expect(subtituloOpcionRecogida(0, 0), 'Sin pendiente');
      expect(subtituloOpcionRecogida(2000, 0), 'Pendiente: 2.000 CUP');
      expect(subtituloOpcionRecogida(0, 5000),
          'Recogido sin aplicar: 5.000 CUP');
      expect(subtituloOpcionRecogida(2000, 5000),
          'Pendiente: 2.000 CUP · Recogido sin aplicar: 5.000 CUP');
    });

    testWidgets(
        'selector y diálogo nombran lo recogido sin aplicar',
        (tester) async {
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await _limpiarSinReset();
        await LocalDb.instance.setMeta(
          'usuarios_apk',
          jsonEncode([
            {
              'telegram_id': 222222,
              'nombre': 'Gabriel',
              'username': 'gabriel',
              'rol': 'entrenador',
            },
          ]),
        );
        // La anticipada de campo: 5000 en mano, sin pagos.
        await registrarEntregaEfectivo(
          entrenadorTelegramId: 222222,
          montoEntregado: 5000,
          autorDuenoId: 735772141,
          permitirAnticipada: true,
        );
        await _esperarSyncInactivo();
      });
      bool? resultado;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                resultado = await registrarRecogidaDesdeRoster(ctx);
              },
              child: const Text('abrir'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('abrir'));
      await _pumpReal(tester, vueltas: 12);
      await _esperarTexto(tester, 'Recogido sin aplicar: 5.000 CUP');
      expect(find.text('Recogido sin aplicar: 5.000 CUP'),
          findsOneWidget,
          reason: 'la fila del selector ya no esconde la '
              'recogida tras un «Sin pendiente»');
      expect(find.text('Sin pendiente'), findsNothing);
      await tester.tap(find.text('Gabriel'));
      await _pumpReal(tester, vueltas: 8);
      await _esperarTexto(tester, 'Pendiente visible: 0 CUP');
      expect(
          // E1-G3: separador de miles con punto (fmtMonto).
          find.textContaining('Ya recogido sin aplicar: 5.000 CUP'),
          findsOneWidget,
          reason: 'el diálogo de monto también lo nombra');
      // P3-M2: el exceso se explica como la casa manda —
      // «Recogido sin aplicar», jamás «quedará en
      // negativo».
      expect(find.textContaining('nunca queda en negativo'),
          findsOneWidget);
      expect(find.textContaining('quedará en negativo'),
          findsNothing);
      await tester.tap(find.text('Cancelar'));
      await _pumpReal(tester, vueltas: 6);
      expect(resultado, isFalse);
    });
  });

  // ARGON-138 P3-A1/P3-B2: la pestaña Caja montada (vía
  // su pilar) enseña la anticipada del entrenador sin
  // pendiente en su sección «Recogido sin aplicar».
  group('E · pestaña Caja', () {
    testWidgets(
        'la anticipada de un entrenador sin pendiente se ve',
        (tester) async {
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await _limpiarSinReset();
        await LocalDb.instance.setMeta(
          'usuarios_apk',
          jsonEncode([
            {
              'telegram_id': 222222,
              'nombre': 'Gabriel',
              'username': 'gabriel',
              'rol': 'entrenador',
            },
          ]),
        );
        // La anticipada YA registrada y viva, sembrada
        // directa en el libro: lo que esta zona prueba es
        // la SUPERFICIE (la pestaña pinta el exceso), no
        // el registro — el registro real lo fijan las
        // zonas B y D. Sembrar vía registrarEntregaEfectivo
        // encolaba la op contra el servidor falso del
        // arnés y el motor en vuelo acababa juzgándola
        // rechazada, lo que limpia la fila del libro
        // (comportamiento correcto en producción: una
        // liquidación rechazada no descuenta) y dejaba la
        // pestaña sin nada que pintar según el timing.
        final d = await LocalDb.instance.db;
        await d.insert('entregas_efectivo', {
          'op_uuid': 'op-entrega-zona-e',
          'entrenador_telegram_id': 222222,
          'monto_entregado': 5000.0,
          'fecha_habana': '2026-11-20',
          'autor_dueno_id': 735772141,
          'creada_ts': '2026-11-20T10:00:00.000',
          'op_ids_json': null,
          'resto_sin_ids': 5000.0,
        });
      });
      await tester.pumpWidget(
          const MaterialApp(home: PilarNegocio(esDueno: true)));
      await _pumpReal(tester, vueltas: 14);
      await _esperarTexto(tester, 'RECOGIDO SIN APLICAR');
      expect(find.text('RECOGIDO SIN APLICAR'), findsOneWidget,
          reason: 'la pestaña Caja gana la sección del '
              'exceso (ARGON-138 P3-A1)');
      // INTEGRACIÓN 1.48 R2 (contrato actualizado a lo
      // adjudicado en F2E-35): la tarjeta del «sin
      // aplicar» ya no repite el rótulo de la sección —
      // manda el importe solo («5.000 CUP») bajo el nombre;
      // y el vacío «Nadie tiene…» ya no compite con los
      // importes recogidos: con «sin aplicar» presente, la
      // tarjeta de vacío no se pinta.
      expect(find.text('5.000 CUP'), findsOneWidget,
          reason: 'el importe del recogido sin aplicar, '
              'sin repetir el rótulo de la sección (F2E-35)');
      expect(
          find.text('Nadie tiene efectivo pendiente de entregar.'),
          findsNothing,
          reason: 'con recogido sin aplicar presente, el '
              'vacío no se pinta (F2E-35): el dinero recogido '
              'es la foto, no el «nadie debe nada»');
    });
  });
}


const _hostReal = 'mjttljkfzntwnzgwjnkk.supabase.co';

class _RedirigirSupabase extends HttpOverrides {
  final int puerto;
  _RedirigirSupabase(this.puerto);
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    HttpOverrides.global = null;
    try {
      return _ClienteRedirigido(HttpClient(context: context), puerto);
    } finally {
      HttpOverrides.global = this;
    }
  }
}

class _ClienteRedirigido implements HttpClient {
  final HttpClient _interno;
  final int _puerto;
  _ClienteRedirigido(this._interno, this._puerto);

  Uri _u(Uri u) => u.host == _hostReal
      ? u.replace(scheme: 'http', host: '127.0.0.1', port: _puerto)
      : u;
  String _h(String h) => h == _hostReal ? '127.0.0.1' : h;
  int _p(String h, int pt) => h == _hostReal ? _puerto : pt;

  @override
  bool get autoUncompress => _interno.autoUncompress;
  @override
  set autoUncompress(bool v) => _interno.autoUncompress = v;
  @override
  Duration? get connectionTimeout => _interno.connectionTimeout;
  @override
  set connectionTimeout(Duration? v) => _interno.connectionTimeout = v;
  @override
  Duration get idleTimeout => _interno.idleTimeout;
  @override
  set idleTimeout(Duration v) => _interno.idleTimeout = v;
  @override
  int? get maxConnectionsPerHost => _interno.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? v) => _interno.maxConnectionsPerHost = v;
  @override
  String? get userAgent => _interno.userAgent;
  @override
  set userAgent(String? v) => _interno.userAgent = v;
  @override
  set findProxy(String Function(Uri url)? f) => _interno.findProxy = f;
  @override
  set connectionFactory(
          Future<ConnectionTask<Socket>> Function(
                  Uri url, String? proxyHost, int? proxyPort)?
              f) =>
      _interno.connectionFactory = f;
  @override
  set authenticate(
          Future<bool> Function(Uri url, String scheme, String? realm)? f) =>
      _interno.authenticate = f;
  @override
  set authenticateProxy(
          Future<bool> Function(
                  String host, int port, String scheme, String? realm)?
              f) =>
      _interno.authenticateProxy = f;
  @override
  set badCertificateCallback(
          bool Function(X509Certificate cert, String host, int port)? f) =>
      _interno.badCertificateCallback = f;
  @override
  set keyLog(void Function(String line)? f) => _interno.keyLog = f;
  @override
  void addProxyCredentials(String host, int port, String realm,
          HttpClientCredentials c) =>
      _interno.addProxyCredentials(_h(host), _p(host, port), realm, c);
  @override
  void addCredentials(
          Uri url, String realm, HttpClientCredentials credentials) =>
      _interno.addCredentials(_u(url), realm, credentials);
  @override
  void close({bool force = false}) => _interno.close(force: force);
  @override
  Future<HttpClientRequest> open(
          String method, String host, int port, String path) =>
      _interno.open(method, _h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _interno.openUrl(method, _u(url));
  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      _interno.get(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> getUrl(Uri url) => _interno.getUrl(_u(url));
  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      _interno.post(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => _interno.postUrl(_u(url));
  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      _interno.put(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> putUrl(Uri url) => _interno.putUrl(_u(url));
  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      _interno.delete(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => _interno.deleteUrl(_u(url));
  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      _interno.head(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> headUrl(Uri url) => _interno.headUrl(_u(url));
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      _interno.patch(_h(host), _p(host, port), path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _interno.patchUrl(_u(url));
}
