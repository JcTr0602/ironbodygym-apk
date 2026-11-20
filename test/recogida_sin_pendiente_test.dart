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

  Future<({double cup, double usd})> pendienteArqueo(int tid) async =>
      (cup: arqueoCup, usd: 0.0);

  Future<double> pendienteDeltaC1(int tid) async => deltaC1;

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
  }) async {
    llamadasRegistrar++;
    entregadoRegistrar = montoEntregado;
    anticipadaRegistrar = permitirAnticipada;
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

Future<void> _pumpReal(WidgetTester tester, {int vueltas = 10}) async {
  await tester.runAsync(() async {
    for (var i = 0; i < vueltas; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 16));
    }
  });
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
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
  });

  group('A · HojaLiquidarArqueo', () {
    Future<void> abrirHoja(WidgetTester tester, _Falsas f,
        List<ResultadoHojaArqueo?> caja) async {
      tester.view.physicalSize = const Size(420, 800);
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

  group('C · Caja de hoy sin pendientes', () {
    Widget pantalla({required List<Map<String, dynamic>> pend,
        required void Function() alRegistrarGeneral}) {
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
          onRegistrarRecogidaGeneral: () async {
            alRegistrarGeneral();
          },
        ),
      );
    }

    testWidgets('sin tarjetas: la puerta general existe y llama',
        (tester) async {
      var llamados = 0;
      await tester.pumpWidget(pantalla(
          pend: const [], alRegistrarGeneral: () => llamados++));
      await tester.pumpAndSettle();
      expect(find.text('Nada pendiente. Todo cuadrado.'),
          findsOneWidget);
      expect(find.text('Registrar recogida…'), findsOneWidget);
      await tester.tap(find.text('Registrar recogida…'));
      await tester.pumpAndSettle();
      expect(llamados, 1);
    });

    testWidgets('con tarjetas: la puerta general no se duplica',
        (tester) async {
      await tester.pumpWidget(pantalla(
        pend: [
          {'id': 111, 'nombre': 'Gabriel', 'n': 2, 'total': 500.0},
        ],
        alRegistrarGeneral: () {},
      ));
      await tester.pumpAndSettle();
      expect(find.text('Recogida 500 CUP'), findsOneWidget,
          reason: 'la tarjeta trae su propia recogida');
      expect(find.text('Registrar recogida…'), findsNothing);
    });
  });
}
