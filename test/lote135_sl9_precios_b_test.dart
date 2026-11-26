/// LOTE 1.35 · SL-9 — Pieza B (chequeo PreciosMetodoScreen) y
/// puros de A1.
///
/// B · VEREDICTO (con el código en la mano): la divergencia
/// ES REAL.
///
/// - PreciosMetodoScreen vive en lib/ui/panel_resto_caja.dart
///   (FUERA del mapa de SL-9: carril excluido expresamente) y
///   su autoguardado llama a `guardarConfigGym({clave: valor})`
///   (lib/bloque2_resto.dart), que escribe SOLO la clave plana
///   en ajustes + op `actualizar_config_gym`. Para la clave
///   'mensualidad_menores' NO toca el blob `tipos_pago`.
/// - `precioMenoresDesdeAjustes` (lib/tipos_pago.dart) lee
///   PRIMERO el blob `tipos_pago` (tipo 'menores') y solo cae
///   a la clave plana si el blob no trae precio válido. Es la
///   fuente única de: negocio.preciosVigentes,
///   precioMenor()/getTiposPago (el cobro), el diagnóstico de
///   admin_secciones y admin.dart.
/// - La OTRA vía de edición (el Panel, aplicarCambiosMontos
///   en lib/ui/config_precios_bancarios.dart) SÍ escribe las
///   dos cosas en una transacción (clave + blob vía
///   blobTiposConPrecioMenores + op guardar_tipos_pago) —
///   corrección A5-D2 de la 1.28, que no se aplicó a la vía
///   C6/PreciosMetodoScreen.
///
/// Consecuencia (en la base de SL-9): tras editar
/// «Mensualidad menores» en PreciosMetodoScreen, la clave
/// plana decía el precio nuevo pero TODO lo que cobra seguía
/// leyendo el precio viejo del blob hasta que alguien
/// guardara por la otra vía.
///
/// CIERRE DEL LOTE: la pieza B se corrigió en SL-X1 —
/// `guardarConfigGym` aplica el patrón A5-D2 (espejo del
/// blob actualizado y op `guardar_tipos_pago` en la misma
/// transacción) — y el coordinador actualizó la fijación de
/// abajo al comportamiento corregido: las dos lecturas ya
/// coinciden tras guardar por la vía PreciosMetodoScreen.
/// La batería discriminante completa de la corrección vive
/// en test/lote135_slx1_precios_test.dart.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque2_resto.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tipos_pago.dart';
import 'package:ironbody_gym/ui/admin.dart';
import 'package:ironbody_gym/ui/config_precios_bancarios.dart';
import 'package:ironbody_gym/ui/panel_resto_caja.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtFalso() {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000dd',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': 'jc@ironbody.local',
    'role': 'authenticated',
    'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

const _blobBase = [
  {'id': 'mensual', 'nombre': 'Mensualidad', 'monto': 2000.0, 'dias': 30, 'activo': true},
  {'id': 'menores', 'nombre': 'Mensualidad menores', 'monto': 1500.0, 'dias': 30, 'activo': true, 'solo_menores': true},
  {'id': 'semanal', 'nombre': 'Semana', 'monto': 600.0, 'dias': 7, 'activo': true},
  {'id': 'quincenal', 'nombre': 'Quincena', 'monto': 1200.0, 'dias': 15, 'activo': true},
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (args, events) {}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.llfbandit.app_links/messages'),
            (call) async => null);
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final sesion = jsonEncode({
      'access_token': _jwtFalso(),
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'refresh-de-mentira',
      'user': {
        'id': '00000000-0000-0000-0000-0000000000dd',
        'aud': 'authenticated',
        'email': 'jc@ironbody.local',
        'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
        'user_metadata': <String, dynamic>{},
        'created_at': '2024-01-01T00:00:00.000Z',
      },
    });
    await Supabase.instance.client.auth.setInitialSession(sesion);
  });

  Future<void> bdConPrecios() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    await LocalDb.instance.setAjustes({
      'mensualidad': 2000.0,
      'mensualidad_menores': 1500.0,
      'tipos_pago': _blobBase,
    });
  }

  group('B · divergencia del precio de menores', () {
    test('la vía PreciosMetodoScreen (guardarConfigGym) mueve '
        'clave Y blob: las lecturas del cobro coinciden '
        '(corrección B de SL-X1)', () async {
      await bdConPrecios();
      // Exactamente la llamada de _autoguardar en
      // PreciosMetodoScreen para 'mensualidad_menores'.
      await guardarConfigGym({'mensualidad_menores': 1800.0});
      final aj = await LocalDb.instance.getAjustes();
      // La clave plana cambió (lo que la pantalla enseña)…
      expect(aj['mensualidad_menores'], 1800.0);
      // …y desde la corrección B también el blob: la fuente
      // única del cobro devuelve el precio nuevo.
      expect(precioMenoresDesdeAjustes(aj), 1800.0,
          reason: 'guardarConfigGym sincroniza el blob '
              'tipos_pago (patrón A5-D2)');
      final tipos = await getTiposPago(soloActivos: false, paraMenor: true);
      expect(tipos.singleWhere((t) => t.id == 'menores').monto, 1800.0,
          reason: 'el diálogo de cobro cobra el precio nuevo');
    });

    // F02-HF (z25_sl9_1-3): la pieza B se prueba DESDE la
    // pantalla real — se monta PreciosMetodoScreen, se
    // edita el campo de menores y se le quita el foco; el
    // cableado de la pantalla (clave, parseo y disparo por
    // foco) es lo que debe producir la op con el blob.
    testWidgets('desde PreciosMetodoScreen: editar menores '
        'y perder el foco encola guardar_tipos_pago con el '
        'blob actualizado', (tester) async {
      await tester.runAsync(bdConPrecios);
      // La pantalla exige dueño también al cargar: se
      // refija la sesión tras recrear la BD (pauta de los
      // demás tests de pantalla del lote).
      final sesion = jsonEncode({
        'access_token': _jwtFalso(),
        'token_type': 'bearer',
        'expires_in': 3600,
        'refresh_token': 'refresh-de-mentira',
        'user': {
          'id': '00000000-0000-0000-0000-0000000000dd',
          'aud': 'authenticated',
          'email': 'jc@ironbody.local',
          'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
          'user_metadata': <String, dynamic>{},
          'created_at': '2024-01-01T00:00:00.000Z',
        },
      });
      await tester.runAsync(() async {
        await Supabase.instance.client.auth.setInitialSession(sesion);
      });
      await tester.pumpWidget(
          const MaterialApp(home: PreciosMetodoScreen()));
      // El campo se busca por el TextField INTERNO: en esta
      // versión de Flutter, TextFormField no expone
      // `decoration` como getter (corrección del coordinador
      // sobre el arnés F02-HF: el error de analyze lo cazó).
      Finder campoPorEtiqueta(String etiqueta) =>
          find.byWidgetPredicate((w) =>
              w is TextField &&
              w.decoration?.labelText == etiqueta);
      final campoMenores = campoPorEtiqueta('Mensualidad menores');
      for (var i = 0;
          i < 40 && campoMenores.evaluate().isEmpty;
          i++) {
        await tester.runAsync(() =>
            Future<void>.delayed(const Duration(milliseconds: 200)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(campoMenores, findsOneWidget,
          reason: 'la pantalla de precios no cargó el campo '
              'de menores');
      await tester.enterText(campoMenores, '1800');
      // Perder el foco (tocar otro campo) dispara el
      // autoguardado de la pantalla.
      await tester.tap(campoPorEtiqueta('Mensualidad (efectivo)'));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() =>
            Future<void>.delayed(const Duration(milliseconds: 200)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      final aj = (await tester.runAsync(
          () => LocalDb.instance.getAjustes()))!;
      expect(aj['mensualidad_menores'], 1800.0,
          reason: 'la pantalla guarda la clave plana de '
              'menores con el valor editado');
      expect(precioMenoresDesdeAjustes(aj), 1800.0,
          reason: 'tras editar en la pantalla, la fuente '
              'única del cobro lee el precio nuevo del blob');
      // E1-G3: lectura cruda de la cola, no pendingOps —
      // guardarConfigGym dispara el push al guardar y el
      // servidor de mentira del arnés puede APLICAR la op
      // antes de esta lectura (pendingOps solo trae
      // pendiente/error y la aplicada desaparece de la
      // lectura sin que la op deje de haber viajado). Lo
      // que la fase prueba es que la op se encoló con el
      // blob actualizado, en cualquier estado final.
      final ops = (await tester.runAsync(() async {
        final d = await LocalDb.instance.db;
        return d.query('ops_queue',
            where: 'tipo = ?', whereArgs: ['guardar_tipos_pago']);
      }))!;
      Map<String, dynamic> payloadDe(Map<String, dynamic> o) =>
          o['payload'] is String
              ? jsonDecode(o['payload'] as String)
                  as Map<String, dynamic>
              : Map<String, dynamic>.from(o['payload'] as Map);
      final deTipos = ops;
      expect(deTipos, isNotEmpty,
          reason: 'la edición desde la pantalla debe viajar '
              'en la op guardar_tipos_pago');
      final tiposOp = payloadDe(deTipos.first)['tipos'] as List;
      final menoresOp = tiposOp
          .whereType<Map>()
          .singleWhere((t) => '${t['id']}' == 'menores');
      expect((menoresOp['monto'] as num).toDouble(), 1800.0,
          reason: 'el blob que viaja en la op lleva el '
              'precio de menores editado en la pantalla');
    });

    test('la vía del Panel (aplicarCambiosMontos) SÍ mantiene '
        'las dos escrituras en acuerdo', () async {
      await bdConPrecios();
      await aplicarCambiosMontos({'mensualidad_menores': 1800.0});
      final aj = await LocalDb.instance.getAjustes();
      expect(aj['mensualidad_menores'], 1800.0);
      expect(precioMenoresDesdeAjustes(aj), 1800.0,
          reason: 'esta vía escribe clave + blob en una '
              'transacción (A5-D2): sin divergencia');
    });
  });

  group('A1 · puros del diff de precios', () {
    test('lineasDiffMontos solo lista lo que cambia, con '
        'viejo → nuevo', () {
      final lineas = lineasDiffMontos(
        {'mensualidad_menores': 1800.0, 'tasa_usd': 250.0},
        {'mensualidad_menores': 1500.0, 'tasa_usd': 250.0},
      );
      expect(lineas, hasLength(1));
      expect(lineas.single, contains('Mensualidad menores'));
      expect(lineas.single, contains('→'));
      // E1-G3: el diff pinta con fmtMonto (punto de miles).
      expect(lineas.single, contains('1.800'));
    });

    test('textoDiffTipoPago vacío si el tipo no cambia', () {
      const t = TipoPago(
          id: 'mensual', nombre: 'Mensualidad', monto: 2000, dias: 30);
      expect(textoDiffTipoPago(t, t), isEmpty);
      const t2 = TipoPago(
          id: 'mensual', nombre: 'Mensualidad', monto: 2500, dias: 30);
      expect(textoDiffTipoPago(t, t2), contains('→'));
      // E1-G3: el diff pinta con fmtMonto (punto de miles).
      expect(textoDiffTipoPago(t, t2), contains('2.500'));
    });

    test('lineasDiffTipos detecta altas, bajas y cambios', () {
      const antes = [
        TipoPago(id: 'mensual', nombre: 'Mensualidad', monto: 2000, dias: 30),
        TipoPago(id: 'semanal', nombre: 'Semana', monto: 600, dias: 7),
      ];
      const despues = [
        TipoPago(id: 'mensual', nombre: 'Mensualidad', monto: 2500, dias: 30),
        TipoPago(id: 'anual', nombre: 'Anual', monto: 20000, dias: 365),
      ];
      final lineas = lineasDiffTipos(antes, despues);
      expect(lineas, hasLength(3));
      expect(lineas.join('\n'), contains('Se elimina: Semana'));
      expect(lineas.join('\n'), contains('Nuevo: Anual'));
    });
  });
}
