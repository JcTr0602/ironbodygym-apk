/// 1.39 «Los dólares cuadran en pantalla» — Argón
/// H-02 + H-05 + H-07 (adjudicados CONFIRMADOS contra
/// integra-138 @ 79ab3f4): la capa de pantalla/restos de
/// la recogida USD.
///
/// - H-02 [ALTA]: el cuadre a WhatsApp de «Pendiente a
///   recoger» netea la pata USD como la CUP — con una
///   recogida parcial pide el neto (60 de 100) y con
///   sobre-recogida nombra el exceso y pide 0, no el
///   bruto que el dueño ya tiene en mano.
/// - H-05 [MEDIA]: la guarda de la confirmación directa
///   juzga el resto del libro SOLO en la moneda de la
///   entrega: una anticipada USD no bloquea la vía CUP.
/// - H-07 [MEDIA]: la pestaña «Entrega C1» de la hoja de
///   arqueo elige moneda y la recogida USD llega a la op
///   con su moneda (antes, CUP fija en toda la pestaña).
///
/// Arnés: el de argon_usd_app_ui_test (FFI + sesión de
/// dueño de mentira + bombeo real intercalado) para la
/// superficie; falsas de costura para la hoja.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque2_resto.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/ui/hoja_liquidar_arqueo.dart';
import 'package:ironbody_gym/ui/pendiente.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _tid = 111;
const _dueno = 735772141;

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
    'access_token': _jwtFalso('jctr0602@ironbody.gym', _dueno),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000ee',
      'aud': 'authenticated',
      'email': 'jctr0602@ironbody.gym',
      'app_metadata': {'telegram_id': _dueno, 'provider': 'email'},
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
    'espejo_entregas_efectivo_usd',
  ]) {
    await db.delete(t);
  }
  await db.delete('meta', where: 'k = ?', whereArgs: ['usuarios_apk']);
  await db.insert(
      'meta',
      {
        'k': 'usuarios_apk',
        'v': jsonEncode([
          {
            'telegram_id': _tid,
            'nombre': 'Duany',
            'username': 'duany',
            'rol': 'entrenador',
          },
        ]),
      },
      conflictAlgorithm: ConflictAlgorithm.replace);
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

/// Una venta de suplementos USD pendiente de entregar,
/// tal como vive en el espejo.
Future<void> _sembrarVentaUsd(int id, double total) async {
  await LocalDb.instance.upsertMirror('ventas_suplementos', id, {
    'id': id,
    'registrado_por': _tid,
    'registrado_por_nombre': 'Duany',
    'precio': total,
    'cantidad': 1,
    'total': total,
    'moneda': 'USD',
    'metodo': 'efectivo',
    'entregado': 0,
    'fecha': '2026-11-21',
  }, 9000 + id);
}

/// Una recogida anticipada USD viva en el libro local
/// (sin ids: resto entero).
Future<void> _sembrarRecogidaLocalUsd(
    double monto, String uuid) async {
  final db = await LocalDb.instance.db;
  await db.insert('entregas_efectivo', {
    'op_uuid': uuid,
    'entrenador_telegram_id': _tid,
    'monto_entregado': monto,
    'fecha_habana': '2026-11-21',
    'autor_dueno_id': _dueno,
    'creada_ts': '2026-11-21T10:00:00',
    'op_ids_json': null,
    'resto_sin_ids': monto,
    'moneda': 'USD',
  });
}

/// Falsas de la hoja «Liquidar Arqueo» para H-07: sin
/// arqueo que cerrar (la hoja arranca en C1), libro CUP
/// 500 y libro USD 80.
class _FalsasHoja {
  int llamadasRegistrar = 0;
  double? entregadoRegistrar;
  String? monedaRegistrar;

  Future<({double cup, double usd})> pendienteArqueo(int tid) async =>
      (cup: 0.0, usd: 0.0);

  Future<double> pendienteDeltaC1(int tid, String moneda) async =>
      moneda == 'USD' ? 80.0 : 500.0;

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
  }) async =>
      'liq-falsa-1';

  Future<String> registrar({
    required int entrenadorTelegramId,
    required double montoEntregado,
    required int autorDuenoId,
    bool permitirAnticipada = false,
    String moneda = 'CUP',
  }) async {
    llamadasRegistrar++;
    entregadoRegistrar = montoEntregado;
    monedaRegistrar = moneda;
    return 'uuid-entrega-falsa';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String? textoCopiado;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform,
            (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<dynamic, dynamic>;
        textoCopiado = args['text'] as String?;
      }
      return null;
    });
  });

  void vista(WidgetTester tester) {
    tester.view.physicalSize = const Size(824, 1830);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
  }

  group('H-05 · la guarda juzga el resto por moneda', () {
    Future<void> sembrarResto(
        String moneda, double resto, String uuid) async {
      final db = await LocalDb.instance.db;
      await db.insert('entregas_efectivo', {
        'op_uuid': uuid,
        'entrenador_telegram_id': _tid,
        'monto_entregado': resto,
        'fecha_habana': '2026-11-21',
        'autor_dueno_id': _dueno,
        'creada_ts': '2026-11-21T10:00:00',
        'op_ids_json': null,
        'resto_sin_ids': resto,
        'moneda': moneda,
      });
    }

    test('sin resto no bloquea; el resto USD no bloquea '
        'la vía CUP y sí la suya; el resto CUP bloquea',
        () async {
      await _bdVacia();
      var b = await bloqueoConfirmarEntregaDirecta(_tid);
      expect(b.bloqueado, isFalse);
      // Anticipada USD viva (resto 3000 USD): la vía
      // directa confirma pagos CUP — ese resto no es
      // suyo y no puede bloquearla para siempre.
      await sembrarResto('USD', 3000, 'op-h05-usd');
      b = await bloqueoConfirmarEntregaDirecta(_tid);
      expect(b.bloqueado, isFalse,
          reason: 'un resto USD no bloquea la '
              'confirmación directa CUP');
      expect(b.porAdelantos, isFalse);
      // En SU moneda, el mismo resto sí bloquea.
      b = await bloqueoConfirmarEntregaDirecta(_tid,
          moneda: 'USD');
      expect(b.bloqueado, isTrue,
          reason: 'juzgado en USD, el resto USD bloquea');
      // Y el resto CUP bloquea la vía CUP, como siempre.
      await sembrarResto('CUP', 500, 'op-h05-cup');
      b = await bloqueoConfirmarEntregaDirecta(_tid);
      expect(b.bloqueado, isTrue);
      expect(b.porAdelantos, isFalse);
    });
  });

  group('H-02 · el cuadre a WhatsApp netea el USD', () {
    Future<void> abrirPendienteYCuadrar(WidgetTester tester) async {
      vista(tester);
      await tester.pumpWidget(
          const MaterialApp(home: PendienteScreen()));
      await _pumpReal(tester, vueltas: 12);
      await _esperarTexto(tester, 'Duany');
      expect(find.text('Duany'), findsWidgets);
      await tester.tap(find.text('Duany').first);
      await _pumpReal(tester, vueltas: 6);
      await _esperarTexto(tester, 'Más acciones');
      // El pliegue «Más acciones» nace bajo el borde de
      // la superficie (412×915): sin desplazarlo a la
      // vista, el toque cae fuera, el pliegue no se abre
      // y las aserciones del cuadre nunca se ejecutan.
      await tester
          .ensureVisible(find.textContaining('Más acciones').first);
      await _pumpReal(tester, vueltas: 4);
      await tester.tap(find.textContaining('Más acciones').first);
      await _pumpReal(tester, vueltas: 6);
      await _esperarTexto(tester, 'Cuadre a WhatsApp');
      await tester
          .ensureVisible(find.text('Cuadre a WhatsApp').first);
      await _pumpReal(tester, vueltas: 4);
      textoCopiado = null;
      await tester.tap(find.text('Cuadre a WhatsApp').first);
      // DIN2-2-11 (1.49): al tocar, el cuadre RE-DERIVA la
      // foto (listado, arrastres, adelantos, libro C1) con
      // lecturas reales de BD antes de componer y copiar:
      // el portapapeles llega tras esa cadena asíncrona,
      // no tras un número fijo de vueltas — se espera a
      // que llegue, con tope.
      for (var i = 0; i < 40 && textoCopiado == null; i++) {
        await _pumpReal(tester, vueltas: 4);
      }
      expect(textoCopiado, isNotNull,
          reason: 'el cuadre llegó al portapapeles');
      // DIN2-2-11: el texto lleva la hora de su foto.
      expect(textoCopiado, contains('(Foto de '),
          reason: 'el cuadre declara la hora de la foto '
              're-derivada al tocar');
    }

    testWidgets('recogida USD parcial (40 de 100): el '
        'Total pide el neto, 60 USD', (tester) async {
      await tester.runAsync(() async {
        await _bdVacia();
        await _sembrarVentaUsd(501, 100);
        await _sembrarRecogidaLocalUsd(40, 'op-h02-parcial');
      });
      await abrirPendienteYCuadrar(tester);
      expect(
          textoCopiado,
          contains('Ya recogido, aplicado a estos pagos: '
              '${fmtMonto(40)} USD'),
          reason: 'lo ya recogido y aplicado se nombra '
              'en USD, como en CUP');
      expect(
          textoCopiado,
          contains('Total: ${fmtMonto(0)} CUP + '
              '${fmtMonto(60)} USD'),
          reason: 'el neto USD es 100 − 40, no el bruto');
      expect(textoCopiado,
          isNot(contains('+ ${fmtMonto(100)} USD')));
    });

    testWidgets('sobre-recogida USD (150 sobre 100): '
        'nombra el exceso y el Total pide 0 USD',
        (tester) async {
      await tester.runAsync(() async {
        await _bdVacia();
        await _sembrarVentaUsd(502, 100);
        await _sembrarRecogidaLocalUsd(150, 'op-h02-sobre');
      });
      await abrirPendienteYCuadrar(tester);
      expect(
          textoCopiado,
          contains(
              'Recogido sin aplicar: ${fmtMonto(50)} USD'),
          reason: 'el exceso sobre lo pendiente se '
              'nombra con su monto');
      expect(
          textoCopiado,
          contains('Ya recogido, aplicado a estos pagos: '
              '${fmtMonto(100)} USD'));
      expect(
          textoCopiado,
          contains('Total: ${fmtMonto(0)} CUP + '
              '${fmtMonto(0)} USD'),
          reason: 'con todo recogido de más, el neto '
              'USD es 0 — el mensaje no puede reclamar '
              'los 100 que el dueño ya tiene en mano');
      expect(textoCopiado,
          isNot(contains('+ ${fmtMonto(100)} USD')));
    });
  });

  group('H-07 · la pestaña Entrega C1 registra en USD',
      () {
    testWidgets('elegir USD en C1: el esperado es el '
        'del libro USD y la entrega llega con su moneda',
        (tester) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final f = _FalsasHoja();
      final caja = List<ResultadoHojaArqueo?>.filled(1, null);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: FilledButton(
                onPressed: () async {
                  caja[0] = await mostrarHojaLiquidarArqueo(
                    ctx,
                    telegramId: _tid,
                    nombre: 'Duany',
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
      // Sin arqueo, la hoja arranca en Entrega C1, en
      // CUP, con el esperado del libro CUP.
      expect(
          find.text('Pendiente en el libro de entregas: '
              '${fmtMonto(500)} CUP'),
          findsOneWidget);
      // La pestaña elige moneda: al pasar a USD, el
      // esperado pasa a ser el del libro USD y el
      // contado se re-siembra con él.
      await tester.tap(find.text('USD'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
          find.text('Pendiente en el libro de entregas: '
              '${fmtMonto(80)} USD'),
          findsOneWidget,
          reason: 'el esperado de C1 en USD es el '
              'pendiente USD, no el CUP disfrazado');
      expect(find.text('${fmtMonto(80)} USD'), findsWidgets);
      // Deslizar registra la entrega: llega a la op
      // con la moneda elegida y el resultado la declara.
      await tester.drag(
          find.byKey(const ValueKey('deslizar-pulgar')),
          const Offset(500, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(f.llamadasRegistrar, 1);
      expect(f.monedaRegistrar, 'USD',
          reason: 'la recogida de la pestaña C1 nace '
              'en la moneda elegida');
      expect(f.entregadoRegistrar, 80);
      expect(caja[0], isNotNull);
      expect(caja[0]!.modo, ModoHojaArqueo.entregaC1);
      expect(caja[0]!.moneda, 'USD');
      expect(caja[0]!.entregado, 80);
    });
  });
}
