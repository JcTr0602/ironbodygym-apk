/// Correcciones del veredicto de Argón M3A (Servicios, 1.39)
/// — cazadores contra la adjudicación
/// (cola-123/gestion/139_argon_servicios/ADJUDICACION_M3A.md).
///
/// Cada test nace ROJO contra la base integra-139 @ afdbf99 y
/// verde con su corrección:
///  01 · el agua suelta NUNCA lleva comisión, ni con override
///       de la UI del dueño «a nombre de» un entrenador.
///  02 · las guardas de saldo del payload miran al ACTOR
///       (dueño operando desde pomo ajeno = bloquea; el
///       entrenador-actor sigue sin bloqueo local: pomo ciego).
///  03a · los resolutores de precios leen las claves sueltas
///       por método que el guardado optimista escribe cuando
///       aún no existe la estructura resuelta.
///  03b · la comisión no puede guardarse por encima del menor
///       precio de dosis activo, ni un precio de dosis por
///       debajo de la comisión vigente.
///  03c · sin métodos activos, el dueño SÍ puede abrir el
///       diálogo (su Consumo Casa no cobra); el botón de la
///       múltiple ya no cuenta el agua como «con precio».
///  05 · el pomo recortado se discrimina por VALOR: clave
///       presente en null = saldo desconocido, no negativo.
///  06 · nada de casts duros `as num?` sobre casa/cuenta_casa:
///       el detalle abre con casa en bool.
///  09a · el descriptor de «Otra igual» no arrastra el
///       cliente_id del comprador anterior.
///  09b · pedir() deduplica solo contra ops PROPIAS de la
///       sesión y solo en 'pendiente'/'enviada' (una en
///       'error' o una ajena no silencian el pedido nuevo).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque3.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/servicios.dart';
import 'package:ironbody_gym/ui/servicios.dart';
import 'package:ironbody_gym/ui/servicios_detalle.dart';
import 'package:ironbody_gym/ui/servicios_precios.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtFalso(String email, int telegramId) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000dd',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesion({
  required String email,
  required int telegramId,
}) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso(email, telegramId),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000dd',
      'aud': 'authenticated',
      'email': email,
      'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

Future<void> _bdVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  try {
    await File(p.join(dir, 'ironbody.db')).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  for (final t in [
    'ops_queue',
    'servicio_pomos',
    'servicio_ventas',
    'servicio_salidas',
    'servicio_agua_movimientos',
    'solicitudes_relleno',
    'suplementos',
    'clientes',
  ]) {
    try {
      await db.delete(t);
    } catch (_) {}
  }
  await db.delete('meta');
}

Future<void> _espejo(
    String tabla, Object id, Map<String, dynamic> data) async {
  final d = await LocalDb.instance.db;
  await d.insert(tabla, {
    'id': id,
    'data': jsonEncode(data),
    'sync_seq': 1,
  });
}

Future<List<Map<String, dynamic>>> _ops(String tipo) async {
  final d = await LocalDb.instance.db;
  return d.query('ops_queue', where: 'tipo = ?', whereArgs: [tipo]);
}

Map<String, dynamic> _payload(Map<String, dynamic> op) =>
    jsonDecode(op['payload'] as String) as Map<String, dynamic>;

/// Sondeo intercalado runAsync+pump (patrón de la casa para
/// pantallas con lecturas FFI bajo FakeAsync).
Future<bool> _esperarTexto(WidgetTester tester, String fragmento) async {
  for (var i = 0; i < 90; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 100));
    if (find.textContaining(fragmento).evaluate().isNotEmpty) {
      return true;
    }
  }
  return false;
}

Future<void> _ciclos(WidgetTester tester, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _drenarSync(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump(const Duration(seconds: 1));
  }
}

const _tidEntrenador = 969869611; // Duany, en las siembras de la casa

/// Pomo del entrenador con [asignadas] dosis + agua común.
Future<void> _sembrarPomoEntrenador({required int asignadas}) async {
  await _espejo('servicio_pomos', 10, {
    'suplemento_id': 1,
    'titular_telegram_id': _tidEntrenador,
    'es_principal': 0,
    'dosis_asignadas': asignadas,
    'dosis_repartidas': 0,
    'activo': 1,
  });
  await _espejo('servicio_agua_movimientos', 1, {
    'tipo': 'entrada',
    'cantidad': 10,
    'costo_unitario': 50,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    // app_links (deep links de Supabase Auth): sin mock, la
    // activación de su canal de eventos lanza
    // MissingPluginException de forma intermitente.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (args, events) {}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.llfbandit.app_links/messages'),
            (call) async => null);
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  group('M3A-03a · resolutores y claves sueltas por método', () {
    test('el precio de transferencia guardado sin estructura '
        'resuelta NO se pierde al releer', () {
      final aj = <String, dynamic>{
        'servicio_precio_sin_agua': 600,
        // Lo que el guardado optimista escribió en local:
        'servicio_precio_racion_transferencia': 800,
        'servicio_activo_racion_efectivo': 0,
      };
      expect(precioServicioMetodo(aj, 'dosis_sin_agua', 'transferencia'),
          800,
          reason: 'sin estructura, el resolutor debe leer la '
              'clave suelta antes de caer al legacy');
      expect(precioServicioMetodo(aj, 'dosis_sin_agua', 'efectivo'),
          600);
      expect(metodoServicioActivo(aj, 'dosis_sin_agua', 'efectivo'),
          isFalse,
          reason: 'el interruptor apagado en local no puede '
              'volver a «activo» al releer');
      expect(metodoServicioActivo(aj, 'dosis_sin_agua', 'transferencia'),
          isTrue);
    });

    test('con estructura resuelta, la estructura sigue '
        'mandando sobre la clave suelta', () {
      final aj = <String, dynamic>{
        'servicio_precio_sin_agua': 600,
        'servicio_precio_racion_transferencia': 800,
        'servicio_precios_metodo': {
          'racion': {'transferencia': 750},
        },
      };
      expect(precioServicioMetodo(aj, 'dosis_sin_agua', 'transferencia'),
          750);
    });
  });

  group('M3A-01/02/05 · payload y saldos (BD)', () {
    setUp(() async {
      await _bdVacia();
      await LocalDb.instance.setMeta(
          'ajustes',
          jsonEncode({
            'servicio_precio_agua': 300,
            'servicio_comision_dosis': 50,
          }));
    });

    test('M3A-01: agua suelta «a nombre de» con override de '
        'comisión nace con comisión 0', () async {
      await _sembrarPomoEntrenador(asignadas: 40);
      await registrarVentaServicio(
        tipo: 'agua_suelta',
        cantidad: 2,
        metodo: 'efectivo',
        vendedorEsDueno: false,
        actorEsDueno: true,
        vendedorId: _tidEntrenador,
        responsableEfectivoId: _tidEntrenador,
        comisionUnitaria: 50,
      );
      final ops = await _ops('venta_servicio');
      expect(ops, hasLength(1));
      expect(_payload(ops.single)['comision_unitaria'], 0,
          reason: 'regla A5 de la casa: el agua suelta nunca '
              'lleva comisión, ni con el campo precargado');
    });

    test('M3A-01 (control): el override en DOSIS sí se '
        'respeta', () async {
      await _sembrarPomoEntrenador(asignadas: 40);
      await registrarVentaServicio(
        tipo: 'dosis_sin_agua',
        pomoId: 10,
        cantidad: 1,
        metodo: 'efectivo',
        vendedorEsDueno: false,
        actorEsDueno: true,
        vendedorId: _tidEntrenador,
        comisionUnitaria: 30,
      );
      final ops = await _ops('venta_servicio');
      expect(_payload(ops.single)['comision_unitaria'], 30);
    });

    test('M3A-02: dueño operando desde el pomo de un '
        'entrenador SIN saldo: la guarda bloquea', () async {
      await _sembrarPomoEntrenador(asignadas: 0);
      await expectLater(
        registrarVentaServicio(
          tipo: 'dosis_sin_agua',
          pomoId: 10,
          cantidad: 1,
          metodo: 'efectivo',
          vendedorEsDueno: false,
          actorEsDueno: true,
          vendedorId: _tidEntrenador,
        ),
        throwsA(isA<ServicioError>()),
        reason: 'la guarda miraba al vendedor atribuido y el '
            'dueño vendía sobre un pomo vacío sin bloqueo',
      );
      expect(await _ops('venta_servicio'), isEmpty);
    });

    test('M3A-02: dueño desde pomo ajeno con saldo 1 y venta '
        'múltiple de 2: la guarda de cantidad bloquea',
        () async {
      await _sembrarPomoEntrenador(asignadas: 1);
      await expectLater(
        registrarVentaMultipleServicio(
          pomoId: 10,
          dosisN: 2,
          pomosM: 0,
          metodo: 'efectivo',
          vendedorEsDueno: false,
          actorEsDueno: true,
          vendedorId: _tidEntrenador,
          topeDosis: 999999,
          topePomos: 10,
        ),
        throwsA(isA<ServicioError>()),
      );
      expect(await _ops('venta_servicio'), isEmpty);
    });

    test('M3A-02 (diseño): el ENTRENADOR-actor sigue sin '
        'bloqueo local por saldo (pomo ciego)', () async {
      await _sembrarPomoEntrenador(asignadas: 0);
      await registrarVentaServicio(
        tipo: 'dosis_sin_agua',
        pomoId: 10,
        cantidad: 1,
        metodo: 'efectivo',
        vendedorEsDueno: false,
        actorEsDueno: false,
        vendedorId: _tidEntrenador,
      );
      expect(await _ops('venta_servicio'), hasLength(1),
          reason: 'al entrenador no se le bloquea ni se le '
              'revela el saldo: el servidor aplica (A3)');
    });

    test('M3A-05: pomo con dosis_asignadas en NULL = saldo '
        'desconocido (null / 0), nunca negativo', () async {
      await _espejo('servicio_pomos', 10, {
        'suplemento_id': 7,
        'titular_telegram_id': 222222,
        'es_principal': 0,
        'activo': 1,
        // La clave VIENE, pero en null (otra serialización
        // posible del servidor/puente).
        'dosis_asignadas': null,
        'dosis_repartidas': null,
      });
      await _espejo('servicio_ventas', 50, {
        'pomo_id': 10,
        'cantidad': 4,
        'op_uuid': 'v-null-1',
      });
      final pomos = await pomosActivosLocal();
      expect(pomos, hasLength(1));
      expect(pomos.single['saldo_local'], isNull,
          reason: 'con la clave en null el saldo es '
              'desconocido; antes salía −4');
      expect(await saldoPomoLocal(10), 0);
    });
  });

  group('M3A-09b · pedir relleno: dedup por sesión y estado',
      () {
    setUp(() async {
      await _bdVacia();
      await _fijarSesion(
          email: 'gabriel@ironbody.gym', telegramId: 222222);
    });

    Future<void> _opPrevia({required String estado}) async {
      await LocalDb.instance.queueOp(
        opUuid: 'op-previa-relleno',
        tipo: kTipoOpSolicitarRelleno,
        payload: {'suplemento_id': 7},
      );
      if (estado != 'pendiente') {
        final d = await LocalDb.instance.db;
        await d.update('ops_queue', {'estado': estado},
            where: 'op_uuid = ?', whereArgs: ['op-previa-relleno']);
      }
    }

    test('una op PROPIA en error no silencia el pedido '
        'nuevo', () async {
      await _opPrevia(estado: 'error');
      await SolicitudesRellenoService.instance
          .pedir(suplementoId: 7);
      expect(await _ops('solicitar_relleno'), hasLength(2),
          reason: 'la dedup solo cubre pendiente/enviada: la '
              'de error ya no es una petición viva');
    });

    test('una op AJENA pendiente no silencia mi pedido',
        () async {
      await _opPrevia(estado: 'pendiente');
      final d = await LocalDb.instance.db;
      await d.update('ops_queue', {'telegram_id': 999999},
          where: 'op_uuid = ?', whereArgs: ['op-previa-relleno']);
      await SolicitudesRellenoService.instance
          .pedir(suplementoId: 7);
      expect(await _ops('solicitar_relleno'), hasLength(2),
          reason: 'la dedup es por sesión: la petición de otro '
              'no es la mía');
    });

    test('una op PROPIA pendiente sí deduplica (doble toque)',
        () async {
      await _opPrevia(estado: 'pendiente');
      await SolicitudesRellenoService.instance
          .pedir(suplementoId: 7);
      expect(await _ops('solicitar_relleno'), hasLength(1));
    });
  });

  group('M3A · contratos de fuente', () {
    test('M3A-09a: las dos escrituras del descriptor de '
        '«Otra igual» guardan cliente_id en null', () {
      final src =
          File('lib/ui/servicios.dart').readAsStringSync();
      final cortes = <int>[];
      var desde = 0;
      while (true) {
        final i = src.indexOf("'ultima_venta_servicio'", desde);
        if (i < 0) break;
        cortes.add(i);
        desde = i + 1;
      }
      expect(cortes.length, greaterThanOrEqualTo(2),
          reason: 'flujo simple y flujo múltiple');
      for (final i in cortes) {
        final tramo = src.substring(i, i + 1700);
        expect(tramo.contains("'cliente_id': null"), isTrue,
            reason: '«Otra igual» es para el SIGUIENTE cliente '
                'del mostrador: arrastrar el cliente anterior '
                'le anota la compra a quien no la hizo');
      }
    });

    test('M3A-06: sin casts duros sobre casa/cuenta_casa en '
        'las pantallas de Servicios', () {
      final ui =
          File('lib/ui/servicios.dart').readAsStringSync();
      final detalle =
          File('lib/ui/servicios_detalle.dart').readAsStringSync();
      expect(ui.contains("['cuenta_casa'] as num?"), isFalse,
          reason: 'cuenta_casa puede venir bool/texto: el punto '
              'tolerante es LocalDb.cuentaCasaDe');
      expect(detalle.contains("['casa'] as num?"), isFalse,
          reason: 'casa puede venir bool/texto: el punto '
              'tolerante es esCasaTolerante');
    });

    test('M3A-01 (UI): el campo de comisión del diálogo no '
        'se pinta para el agua y comisionForm la excluye',
        () {
      final src =
          File('lib/ui/servicios.dart').readAsStringSync();
      final idxClase = src.indexOf('class _DialogoVentaServicioState');
      final tramo = src.substring(idxClase);
      final iCond = tramo.indexOf('if (vendedorSel != _miTid)');
      expect(iCond, greaterThanOrEqualTo(0));
      expect(
          tramo
              .substring(iCond, iCond + 140)
              .contains("tipo != 'agua_suelta'"),
          isTrue,
          reason: 'para el agua el campo ni se ofrece: su '
              'comisión es 0 por regla');
      final iForm = src.indexOf('final comisionForm');
      expect(
          src
              .substring(iForm, iForm + 320)
              .contains("tipo != 'agua_suelta'"),
          isTrue);
    });

    test('M3A-03c: «Venta múltiple» ya no cuenta el agua '
        'suelta como producto con precio', () {
      final src =
          File('lib/ui/servicios.dart').readAsStringSync();
      final i = src.indexOf('final hayConPrecio');
      expect(i, greaterThanOrEqualTo(0));
      final tramo = src.substring(i, i + 260);
      expect(tramo.contains('hayConPrecio'), isTrue);
      expect(tramo.contains("'agua_suelta'"), isFalse,
          reason: 'la múltiple solo vende dosis: el agua con '
              'precio no puede habilitarla sola');
    });
  });

  group('M3A-03b · Precios y comisión: techos al guardar', () {
    Future<void> preparar(WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        await _bdVacia();
        await LocalDb.instance.setAjustes({
          'servicio_precio_sin_agua': 600,
          'servicio_precio_con_agua': 900,
          'servicio_precio_agua': 300,
          'servicio_comision_dosis': 50,
        });
        await _fijarSesion(
            email: 'jctr0602@ironbody.gym', telegramId: 735772141);
      });
      await tester.pumpWidget(
          const MaterialApp(home: ServiciosPreciosScreen()));
      expect(await _esperarTexto(tester, 'Dosis'), isTrue);
      await _ciclos(tester);
    }

    testWidgets('comisión por encima del menor precio de '
        'dosis activo: no se guarda', (tester) async {
      await preparar(tester);
      // El último campo de moneda es la comisión.
      await tester.enterText(find.byType(TextFormField).last, '5000');
      await _ciclos(tester, 4);
      await tester
          .tap(find.widgetWithText(FilledButton, 'Guardar').last);
      expect(
          await _esperarTexto(
              tester, 'supera el menor precio de dosis'),
          isTrue,
          reason: 'guardar 5000 con dosis a 600 dejaría TODAS '
              'las ventas de entrenador rebotando en el payload');
      final ops = (await tester.runAsync(() async {
        final db = await LocalDb.instance.db;
        return db.query('ops_queue',
            where: 'tipo = ?', whereArgs: ['ajuste']);
      }))!;
      expect(ops, isEmpty);
      await _drenarSync(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('precio de dosis por debajo de la comisión '
        'vigente: no se guarda', (tester) async {
      await preparar(tester);
      // El primer campo de moneda es el efectivo de la ración.
      await tester.enterText(find.byType(TextFormField).first, '40');
      await _ciclos(tester, 4);
      await tester
          .tap(find.widgetWithText(FilledButton, 'Guardar').first);
      expect(
          await _esperarTexto(
              tester, 'por debajo de la comisión vigente'),
          isTrue);
      final ops = (await tester.runAsync(() async {
        final db = await LocalDb.instance.db;
        return db.query('ops_queue',
            where: 'tipo = ?', whereArgs: ['ajuste']);
      }))!;
      expect(ops, isEmpty);
      await _drenarSync(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('M3A-06 · detalle de venta con casa en bool', () {
    testWidgets('mostrarDetalleVentaServicio abre con '
        'casa: true (sin TypeError)', (tester) async {
      await tester.runAsync(() async {
        await _bdVacia();
      });
      await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: SizedBox())));
      Object? error;
      unawaited(mostrarDetalleVentaServicio(
        tester.element(find.byType(Scaffold)),
        venta: {
          'id': 1,
          'tipo': 'dosis_sin_agua',
          'cantidad': 1,
          'precio_unitario': 600,
          'metodo': 'efectivo',
          // El espejo puede traer la bandera como bool:
          'casa': true,
          'fecha': '2026-11-23',
          'cliente_nombre': 'Ana',
          'registrado_por_nombre': 'Duany',
        },
        pomos: const [],
        yaReversada: false,
        onRevertir: (_) {},
      ).then((_) {}, onError: (Object e) { error = e; }));
      final ok = await _esperarTexto(tester, 'Cuenta a la Casa');
      expect(error, isNull,
          reason: 'el cast (casa as num?) lanzaba TypeError '
              'con la fila en bool');
      expect(ok, isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('M3A-03c · el dueño abre su Consumo Casa sin '
      'métodos activos', () {
    testWidgets('producto sin métodos: el diálogo de venta '
        'se abre para el dueño', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await _bdVacia();
        await _espejo('suplementos', 1, {'id': 1, 'nombre': 'C4'});
        await _espejo('servicio_pomos', 10, {
          'suplemento_id': 1,
          'titular_telegram_id': 735772141,
          'es_principal': 1,
          'dosis_asignadas': 40,
          'dosis_repartidas': 0,
          'activo': 1,
        });
        await LocalDb.instance.setAjustes({
          'servicio_precios_metodo': {
            'racion': {
              'efectivo': 600,
              'transferencia': 800,
              'activo_efectivo': false,
              'activo_transferencia': false,
            },
            'combo': {
              'efectivo': 900,
              'transferencia': 1200,
              'activo_efectivo': false,
              'activo_transferencia': false,
            },
            'agua': {
              'efectivo': 300,
              'transferencia': 400,
              'activo_efectivo': true,
              'activo_transferencia': true,
            },
          },
          'servicio_precio_sin_agua': 600,
          'servicio_precio_con_agua': 900,
          'servicio_precio_agua': 300,
          'servicio_comision_dosis': 50,
        });
        await _fijarSesion(
            email: 'jctr0602@ironbody.gym', telegramId: 735772141);
      });
      await tester.pumpWidget(const MaterialApp(
          home: ServiciosScreen(tipoInicial: 'dosis_sin_agua')));
      expect(
          await _esperarTexto(
              tester, 'Consumo Casa (para el dueño)'),
          isTrue,
          reason: 'la Casa no cobra y no se afecta por los '
              'métodos: el corte de «sin método activo» no '
              'puede cerrar el diálogo al dueño');
      await _drenarSync(tester);
      expect(tester.takeException(), isNull);
    });
  });
}
