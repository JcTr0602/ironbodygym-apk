/// 1.37 (H4) — costuras de UI de la recogida:
/// - El diálogo compartido prellena con el pendiente y
///   devuelve el monto (con pendiente cero abre vacío: es
///   el caso de la recogida antes del primer pago).
/// - El selector lista también al entrenador SIN pendiente
///   («Sin pendiente») y devuelve la opción tocada.
/// - PendienteScreen (sesión de dueño, FFI real): la puerta
///   de pantalla existe con la lista VACÍA; la tarjeta trae
///   «Registrar recogida…» en su pliegue («Más acciones
///   (5)»); y un entrenador que SOLO tiene recogida aparece
///   con su línea «Recogido sin aplicar».
///
/// Arnés: el de lote135_sl5b (FFI + sesión de mentira +
/// bombeo real intercalado).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque2_resto.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/pendiente.dart';
import 'package:ironbody_gym/ui/recogida.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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

  group('DialogoRegistrarRecogida', () {
    Future<String?> abrirDialogo(
        WidgetTester tester, double pendiente) async {
      String? resultado;
      var devuelto = false;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                resultado = await showDialog<String>(
                  context: ctx,
                  builder: (_) => DialogoRegistrarRecogida(
                      nombre: 'Duany', pendiente: pendiente),
                );
                devuelto = true;
              },
              child: const Text('abrir'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      // 1.41 (pieza 9c): confirmar deslizando.
      await tester.ensureVisible(
          find.byKey(const ValueKey('deslizar-pulgar')));
      await tester.pumpAndSettle();
      await tester.drag(
          find.byKey(const ValueKey('deslizar-pulgar')),
          const Offset(600, 0));
      await tester.pumpAndSettle();
      expect(devuelto, isTrue);
      return resultado;
    }

    testWidgets('prellena con el pendiente y devuelve el monto',
        (tester) async {
      final r = await abrirDialogo(tester, 2000);
      expect(r, '2000');
    });

    testWidgets('con pendiente cero abre vacío (recogida anticipada)',
        (tester) async {
      String? resultado;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                resultado = await showDialog<String>(
                  context: ctx,
                  builder: (_) => const DialogoRegistrarRecogida(
                      nombre: 'Duany', pendiente: 0),
                );
              },
              child: const Text('abrir'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      expect(find.text('Pendiente visible: 0 CUP'), findsOneWidget);
      final campo = tester.widget<TextField>(find.byType(TextField));
      expect(campo.controller?.text, '');
      await tester.enterText(find.byType(TextField), '5000');
      // 1.41 (pieza 9c): confirmar deslizando.
      await tester.ensureVisible(
          find.byKey(const ValueKey('deslizar-pulgar')));
      await tester.pumpAndSettle();
      await tester.drag(
          find.byKey(const ValueKey('deslizar-pulgar')),
          const Offset(600, 0));
      await tester.pumpAndSettle();
      expect(resultado, '5000');
    });
  });

  group('DialogoSelectorRecogida', () {
    testWidgets('lista al entrenador sin pendiente y lo devuelve',
        (tester) async {
      ({int telegramId, String nombre, double pendiente})? elegido;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                elegido = await showDialog<
                    ({int telegramId, String nombre, double pendiente})>(
                  context: ctx,
                  builder: (_) => const DialogoSelectorRecogida(
                    opciones: [
                      (telegramId: 111, nombre: 'Duany', pendiente: 2000),
                      (telegramId: 222, nombre: 'Gabriel', pendiente: 0),
                    ],
                  ),
                );
              },
              child: const Text('abrir'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      expect(find.text('Sin pendiente'), findsOneWidget);
      await tester.tap(find.text('Gabriel'));
      await tester.pumpAndSettle();
      expect(elegido?.telegramId, 222);
    });
  });

  group('PendienteScreen · puertas de la recogida', () {
    Future<void> abrirPendiente(WidgetTester tester) async {
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await tester.pumpWidget(
            const MaterialApp(home: PendienteScreen()));
      });
      await _pumpReal(tester, vueltas: 12);
    }

    testWidgets('lista vacía: la puerta de pantalla existe',
        (tester) async {
      await tester.runAsync(_bdVacia);
      await abrirPendiente(tester);
      await _esperarTexto(tester, 'Nada pendiente de recoger.');
      expect(find.text('Nada pendiente de recoger.'), findsOneWidget);
      expect(find.text('Registrar recogida…'), findsOneWidget,
          reason: 'la recogida no depende de que haya lista');
      expect(find.text('¿Te entregaron dinero en mano?'),
          findsOneWidget);
    });

    testWidgets(
        'la tarjeta trae «Registrar recogida…» en su pliegue',
        (tester) async {
      await tester.runAsync(() async {
        await _bdVacia();
        final db = LocalDb.instance;
        await db.upsertMirror('pagos_diarios', 1, {
          'fecha': '2026-11-19',
          'total': 200,
          'metodo': 'efectivo',
          'registrado_por': 222222,
          'registrado_por_nombre': 'Gabriel',
        }, 9000);
        await db.setMeta(
          'usuarios_apk',
          jsonEncode([
            {'telegram_id': 222222, 'nombre': 'Gabriel', 'username': 'gabriel'},
          ]),
        );
      });
      await abrirPendiente(tester);
      await _esperarTexto(tester, 'Gabriel');
      expect(find.text('Gabriel'), findsWidgets);
      await tester.tap(find.text('Gabriel').first);
      await _pumpReal(tester, vueltas: 6);
      await _esperarTexto(tester, 'Más acciones (5)');
      await tester.tap(find.text('Más acciones (5)'));
      await _pumpReal(tester, vueltas: 6);
      await _esperarTexto(tester, 'Registrar recogida…');
      expect(find.text('Registrar recogida…'), findsWidgets);
    });

    testWidgets(
        'solo recogida: tarjeta sintética con «Recogido sin aplicar»',
        (tester) async {
      await tester.runAsync(() async {
        await _bdVacia();
        final db = LocalDb.instance;
        await db.setMeta(
          'usuarios_apk',
          jsonEncode([
            {'telegram_id': 222222, 'nombre': 'Gabriel', 'username': 'gabriel'},
          ]),
        );
        // La recogida real, sin ningún pago del entrenador.
        await registrarEntregaEfectivo(
          entrenadorTelegramId: 222222,
          montoEntregado: 5000,
          autorDuenoId: 735772141,
          permitirAnticipada: true,
        );
      });
      await abrirPendiente(tester);
      await _esperarTexto(tester, 'Gabriel');
      expect(find.text('Gabriel'), findsWidgets);
      expect(find.text('Recogida anticipada sin pagos que la cubran'),
          findsOneWidget);
      await tester.tap(find.text('Gabriel').first);
      await _pumpReal(tester, vueltas: 6);
      await _esperarTexto(tester, 'Recogido sin aplicar');
      expect(find.text('Recogido sin aplicar'), findsOneWidget);
      // E1-G3: separador de miles con punto (fmtMonto).
      expect(find.text('5.000 CUP'), findsWidgets);
    });
  });
}
